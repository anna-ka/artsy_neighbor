defmodule ArtsyNeighborWeb.ReviewLive.OfProductsStepTest do
  @moduledoc """
  "Done — back to order" on the page where the buyer reviews the works.
  It asks first, every time, when a card has stars or text that weren't
  submitted (walk-through W8), or when a work has no review yet and one
  can still be written (her decision 2026-12-21); otherwise it goes
  straight to the order.
  """
  use ArtsyNeighborWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ArtsyNeighbor.AccountsFixtures
  import ArtsyNeighbor.ArtistsFixtures
  import ArtsyNeighbor.ProductsFixtures
  import ArtsyNeighbor.OrdersFixtures, only: [complete_order: 2]
  import ArtsyNeighbor.ReviewsFixtures, only: [product_review_fixture: 1]

  alias ArtsyNeighbor.{Conversations, Orders, Repo}
  alias ArtsyNeighbor.Accounts.Scope

  # An order of two works ("Heron" and "Kelp"), completed `days_ago`
  # days ago (yesterday by default), and the review page opened by its
  # buyer.
  defp open_review_page(conn, days_ago \\ 1) do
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

    order = complete_order(order, days_ago)
    %{order: order, buyer: buyer, heron: heron, kelp: kelp, conn: log_in_user(conn, buyer)}
  end

  defp live_page(%{conn: conn, order: order}) do
    {:ok, view, _html} = live(conn, ~p"/orders/#{order.id}/review/products")
    view
  end

  defp click_done(view), do: view |> element("button", "Done — back to order") |> render_click()

  # A saved review of `product` by the order's buyer, put in directly.
  defp saved_review(sale, product) do
    product_review_fixture(%{
      order_id: sale.order.id,
      product_id: product.id,
      reviewer_id: sale.buyer.id
    })
  end

  describe "works not reviewed yet" do
    test "with every work reviewed, Done goes straight to the order", %{conn: conn} do
      sale = open_review_page(conn)
      saved_review(sale, sale.heron)
      saved_review(sale, sale.kelp)
      view = live_page(sale)

      click_done(view)

      assert_redirect(view, ~p"/orders/#{sale.order.id}")
    end

    test "with nothing reviewed, Done reminds of both works", %{conn: conn} do
      sale = open_review_page(conn)
      view = live_page(sale)

      html = click_done(view)

      assert html =~ "You haven&#39;t reviewed Heron and Kelp yet."
      assert has_element?(view, "button", "Review them now")
      refute has_element?(view, "#unsaved-reviews-warning")
      refute has_element?(view, "button", "Done — back to order")
    end

    test "a work reviewed earlier isn't named", %{conn: conn} do
      sale = open_review_page(conn)
      saved_review(sale, sale.heron)
      view = live_page(sale)

      html = click_done(view)

      assert html =~ "You haven&#39;t reviewed Kelp yet."
      refute html =~ "reviewed Heron"
      assert has_element?(view, "button", "Review it now")
      assert has_element?(view, "button", "Skip it for now")
    end

    test "Review them now closes the reminder, and Done asks again", %{conn: conn} do
      sale = open_review_page(conn)
      view = live_page(sale)

      click_done(view)
      view |> element("button", "Review them now") |> render_click()

      refute has_element?(view, "#unreviewed-works-reminder")

      click_done(view)
      assert has_element?(view, "#unreviewed-works-reminder")
    end

    test "the question is a pop-up; Escape or a click outside it closes it", %{conn: conn} do
      sale = open_review_page(conn)
      view = live_page(sale)

      click_done(view)
      assert has_element?(view, ".modal.modal-open #unreviewed-works-reminder[role='dialog']")

      view |> element(".modal.modal-open") |> render_keydown(%{"key" => "Escape"})
      refute has_element?(view, ".modal")

      click_done(view)
      view |> element(".modal-backdrop") |> render_click()
      refute has_element?(view, ".modal")
      assert has_element?(view, "button", "Done — back to order")
    end

    test "Skip them for now goes to the order", %{conn: conn} do
      sale = open_review_page(conn)
      view = live_page(sale)

      click_done(view)
      view |> element("#unreviewed-works-reminder button", "Skip them for now") |> render_click()

      assert_redirect(view, ~p"/orders/#{sale.order.id}")
    end

    test "after submitting one card, Done names only the other work", %{conn: conn} do
      sale = open_review_page(conn)
      view = live_page(sale)
      heron_id = to_string(sale.heron.id)

      render_click(view, "set_stars", %{"product-id" => heron_id, "stars" => "4"})
      render_submit(view, "submit_product", %{"product_id" => heron_id, "body" => "Lovely"})

      assert click_done(view) =~ "You haven&#39;t reviewed Kelp yet."
    end

    test "a review the buyer deleted counts as not reviewed", %{conn: conn} do
      sale = open_review_page(conn)

      sale
      |> saved_review(sale.heron)
      |> Ecto.Changeset.change(status: :removed)
      |> Repo.update!()

      saved_review(sale, sale.kelp)
      view = live_page(sale)

      assert click_done(view) =~ "You haven&#39;t reviewed Heron yet."
    end

    test "a work whose review the site's team removed isn't asked about", %{conn: conn} do
      sale = open_review_page(conn)

      sale
      |> saved_review(sale.heron)
      |> Ecto.Changeset.change(status: :removed, removed_by_admin: true)
      |> Repo.update!()

      saved_review(sale, sale.kelp)
      view = live_page(sale)

      click_done(view)

      assert_redirect(view, ~p"/orders/#{sale.order.id}")
    end

    test "a page left open past the review window doesn't remind", %{conn: conn} do
      sale = open_review_page(conn, 13)
      view = live_page(sale)

      # The window closes while the page is open (as if a day passed).
      sale.order
      |> Ecto.Changeset.change(completed_at: DateTime.add(sale.order.completed_at, -2, :day))
      |> Repo.update!()

      click_done(view)

      assert_redirect(view, ~p"/orders/#{sale.order.id}")
    end

    test "a submit refused because the window closed shows the cards as closed", %{conn: conn} do
      sale = open_review_page(conn, 13)
      view = live_page(sale)
      heron_id = to_string(sale.heron.id)

      sale.order
      |> Ecto.Changeset.change(completed_at: DateTime.add(sale.order.completed_at, -2, :day))
      |> Repo.update!()

      render_click(view, "set_stars", %{"product-id" => heron_id, "stars" => "4"})
      html = render_submit(view, "submit_product", %{"product_id" => heron_id, "body" => ""})

      assert html =~ "The review window for this order has closed."
      # Kelp's card no longer offers a form.
      refute has_element?(view, "#product-review-form-#{sale.kelp.id}")
    end

    test "after the review window, works without a review aren't asked about", %{conn: conn} do
      # Completed 20 days ago: no new reviews, but the one of Heron was
      # just written, so it can still be changed and the page opens.
      sale = open_review_page(conn, 20)
      saved_review(sale, sale.heron)
      view = live_page(sale)

      click_done(view)

      assert_redirect(view, ~p"/orders/#{sale.order.id}")
    end
  end

  test "with stars not submitted, Done asks first and names the work", %{conn: conn} do
    sale = open_review_page(conn)
    view = live_page(sale)

    render_click(view, "set_stars", %{"product-id" => to_string(sale.heron.id), "stars" => "4"})
    html = click_done(view)

    assert html =~ "You haven&#39;t submitted your review of Heron."
    refute html =~ "Kelp."
    # The unsaved stars come first; no reminder about Kelp beside it.
    refute has_element?(view, "#unreviewed-works-reminder")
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

  test "submitting a card closes the question, and it doesn't come back by itself", %{
    conn: conn
  } do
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
    refute has_element?(view, "#unreviewed-works-reminder")
    assert has_element?(view, "button", "Done — back to order")
  end

  test "editing a saved review without changing it doesn't count as unsaved", %{conn: conn} do
    sale = open_review_page(conn)

    saved_review(sale, sale.heron)
    saved_review(sale, sale.kelp)

    view = live_page(sale)
    render_click(view, "edit_product", %{"product-id" => to_string(sale.heron.id)})
    click_done(view)

    assert_redirect(view, ~p"/orders/#{sale.order.id}")
  end

  test "changing the stars of a saved review counts as unsaved", %{conn: conn} do
    sale = open_review_page(conn)

    review = saved_review(sale, sale.heron)

    view = live_page(sale)
    heron_id = to_string(sale.heron.id)
    render_click(view, "edit_product", %{"product-id" => heron_id})
    new_stars = if review.stars == 5, do: "1", else: "5"
    render_click(view, "set_stars", %{"product-id" => heron_id, "stars" => new_stars})

    assert click_done(view) =~ "your review of Heron."
  end
end
