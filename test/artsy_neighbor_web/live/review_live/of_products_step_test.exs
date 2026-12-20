defmodule ArtsyNeighborWeb.ReviewLive.OfProductsStepTest do
  @moduledoc """
  "Done — back to order" on the page where the buyer reviews the works:
  it asks first when a card has stars or text that weren't submitted
  (walk-through W8), and goes straight to the order otherwise.
  """
  use ArtsyNeighborWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ArtsyNeighbor.AccountsFixtures
  import ArtsyNeighbor.ArtistsFixtures
  import ArtsyNeighbor.ProductsFixtures
  import ArtsyNeighbor.OrdersFixtures, only: [complete_order: 2]
  import ArtsyNeighbor.ReviewsFixtures, only: [product_review_fixture: 1]

  alias ArtsyNeighbor.{Conversations, Orders}
  alias ArtsyNeighbor.Accounts.Scope

  # An order of two works ("Heron" and "Kelp"), completed yesterday, and
  # the review page opened by its buyer.
  defp open_review_page(conn) do
    buyer = user_fixture()
    artist = artist_fixture()
    heron = product_fixture(artist_id: artist.id, title: "Heron")
    kelp = product_fixture(artist_id: artist.id, title: "Kelp")
    {:ok, conversation} = Conversations.find_or_create_conversation(buyer.id, artist.id)

    {:ok, order} =
      Orders.create_order(Scope.for_user(buyer), conversation, [
        %{product: heron, quantity: 1},
        %{product: kelp, quantity: 1}
      ])

    order = complete_order(order, 1)
    %{order: order, buyer: buyer, heron: heron, kelp: kelp, conn: log_in_user(conn, buyer)}
  end

  defp live_page(%{conn: conn, order: order}) do
    {:ok, view, _html} = live(conn, ~p"/orders/#{order.id}/review/products")
    view
  end

  defp click_done(view), do: view |> element("button", "Done — back to order") |> render_click()

  test "with nothing typed, Done goes straight to the order", %{conn: conn} do
    sale = open_review_page(conn)
    view = live_page(sale)

    click_done(view)

    assert_redirect(view, ~p"/orders/#{sale.order.id}")
  end

  test "with stars not submitted, Done asks first and names the work", %{conn: conn} do
    sale = open_review_page(conn)
    view = live_page(sale)

    render_click(view, "set_stars", %{"product-id" => to_string(sale.heron.id), "stars" => "4"})
    html = click_done(view)

    assert html =~ "You haven&#39;t submitted your review of Heron."
    refute html =~ "Kelp."
    refute has_element?(view, "button", "Done — back to order")
  end

  test "with text not submitted on two cards, both works are named", %{conn: conn} do
    sale = open_review_page(conn)
    view = live_page(sale)

    render_click(view, "set_stars", %{"product-id" => to_string(sale.heron.id), "stars" => "4"})

    view
    |> form("#product-review-form-#{sale.kelp.id}", %{"body" => "Lovely"})
    |> render_change()

    assert click_done(view) =~ "your review of Heron and Kelp."
  end

  test "Stay and submit closes the question and keeps what was typed", %{conn: conn} do
    sale = open_review_page(conn)
    view = live_page(sale)

    view
    |> form("#product-review-form-#{sale.heron.id}", %{"body" => "Lovely"})
    |> render_change()

    click_done(view)
    html = view |> element("button", "Stay and submit") |> render_click()

    refute has_element?(view, "#unsaved-reviews-warning")
    assert has_element?(view, "button", "Done — back to order")
    assert html =~ "Lovely"
  end

  test "Leave without saving goes to the order and saves nothing", %{conn: conn} do
    sale = open_review_page(conn)
    view = live_page(sale)

    render_click(view, "set_stars", %{"product-id" => to_string(sale.heron.id), "stars" => "4"})
    click_done(view)
    view |> element("button", "Leave without saving") |> render_click()

    assert_redirect(view, ~p"/orders/#{sale.order.id}")
    assert ArtsyNeighbor.Reviews.get_product_reviews_for_order(sale.order.id) == []
  end

  test "after the card is submitted, Done goes straight to the order", %{conn: conn} do
    sale = open_review_page(conn)
    view = live_page(sale)
    heron_id = to_string(sale.heron.id)

    render_click(view, "set_stars", %{"product-id" => heron_id, "stars" => "4"})
    render_submit(view, "submit_product", %{"product_id" => heron_id, "body" => "Lovely"})
    click_done(view)

    assert_redirect(view, ~p"/orders/#{sale.order.id}")
  end

  test "submitting the last unsaved card closes the question for good", %{conn: conn} do
    sale = open_review_page(conn)
    view = live_page(sale)
    heron_id = to_string(sale.heron.id)

    render_click(view, "set_stars", %{"product-id" => heron_id, "stars" => "4"})
    click_done(view)
    # The card's own button, not "Stay and submit".
    render_submit(view, "submit_product", %{"product_id" => heron_id, "body" => ""})

    # Typing on the other card later doesn't bring the question back.
    view
    |> form("#product-review-form-#{sale.kelp.id}", %{"body" => "Lovely"})
    |> render_change()

    refute has_element?(view, "#unsaved-reviews-warning")
    assert has_element?(view, "button", "Done — back to order")
  end

  test "editing a saved review without changing it doesn't count as unsaved", %{conn: conn} do
    sale = open_review_page(conn)

    product_review_fixture(%{
      order_id: sale.order.id,
      product_id: sale.heron.id,
      reviewer_id: sale.buyer.id
    })

    view = live_page(sale)
    render_click(view, "edit_product", %{"product-id" => to_string(sale.heron.id)})
    click_done(view)

    assert_redirect(view, ~p"/orders/#{sale.order.id}")
  end

  test "changing the stars of a saved review counts as unsaved", %{conn: conn} do
    sale = open_review_page(conn)

    review =
      product_review_fixture(%{
        order_id: sale.order.id,
        product_id: sale.heron.id,
        reviewer_id: sale.buyer.id
      })

    view = live_page(sale)
    heron_id = to_string(sale.heron.id)
    render_click(view, "edit_product", %{"product-id" => heron_id})
    new_stars = if review.stars == 5, do: "1", else: "5"
    render_click(view, "set_stars", %{"product-id" => heron_id, "stars" => new_stars})

    assert click_done(view) =~ "your review of Heron."
  end
end
