defmodule ArtsyNeighborWeb.ReviewWindowsTest do
  @moduledoc """
  The review pages and the two order pages follow the review rules
  agreed on 2026-12-04 (audit C-8, NOTES step 2 item 8):

    * a new review can be written while the order's review window is
      open; an existing one can be changed while its own edit window is
      open, also after the review window has closed;
    * deleting one's own review doesn't hide the other side's again.
  """
  use ArtsyNeighborWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ArtsyNeighbor.AccountsFixtures
  import ArtsyNeighbor.ArtistsFixtures
  import ArtsyNeighbor.ProductsFixtures
  import ArtsyNeighbor.OrdersFixtures, only: [complete_order: 2, review_window_over_days: 0]

  import ArtsyNeighbor.ReviewsFixtures,
    only: [
      vendor_review_fixture: 1,
      buyer_review_fixture: 1,
      product_review_fixture: 1,
      backdate_submission: 2
    ]

  alias ArtsyNeighbor.{Conversations, Orders, Repo, Reviews}
  alias ArtsyNeighbor.Accounts.{Scope, User}
  alias ArtsyNeighborWeb.OrderFormatters

  # An order of two works, completed `days_ago` days ago, with its
  # buyer and vendor.
  defp completed_order(days_ago) do
    buyer = user_fixture()
    artist = artist_fixture()
    product = product_fixture(artist_id: artist.id, title: "Heron")
    other_product = product_fixture(artist_id: artist.id, title: "Kelp")
    {:ok, conversation} = Conversations.find_or_create_conversation(buyer.id, artist.id)

    {:ok, order} =
      Orders.create_order(Scope.for_user(buyer), conversation, [
        %{product: product, quantity: 1},
        %{product: other_product, quantity: 1}
      ])

    order = complete_order(order, days_ago)
    vendor = Repo.get!(User, artist.user_id)

    %{
      order: order,
      buyer: buyer,
      vendor: vendor,
      artist: artist,
      product: product,
      other_product: other_product
    }
  end

  # Moves the order's completion back so that its review window is over,
  # as if the window closed while a page stayed open.
  defp close_window(order) do
    complete_order(order, review_window_over_days())
  end

  defp review_of_vendor(%{order: order, buyer: buyer, artist: artist}) do
    vendor_review_fixture(%{order_id: order.id, reviewer_id: buyer.id, artist_id: artist.id})
  end

  defp review_of_buyer(%{order: order, buyer: buyer, artist: artist}) do
    buyer_review_fixture(%{
      order_id: order.id,
      reviewer_id: artist.user_id,
      buyer_id: buyer.id,
      body: "Lovely to deal with"
    })
  end

  describe "the buyer's review of the vendor" do
    test "an existing review can be changed after the review window", %{conn: conn} do
      sale = completed_order(review_window_over_days())
      review = review_of_vendor(sale)

      {:ok, view, html} =
        live(log_in_user(conn, sale.buyer), ~p"/orders/#{sale.order.id}/review/vendor")

      assert html =~ "Edit your vendor review"
      # The date and the time of day: the window closes at that time.
      closes_at = OrderFormatters.format_dt(Reviews.edit_window_closes_at(review))
      assert html =~ "You can change this review until #{closes_at}."
      # No works page to skip to: no work reviewed, and the window closed.
      refute html =~ "Skip to product reviews"
      assert html =~ "Back to the order"

      render_click(view, "set_stars", %{"stars" => "3"})
      render_submit(view, "submit", %{})

      assert Repo.reload!(review).stars == 3
      # Back to the order with the thank-you, not to the closed works page.
      flash = assert_redirect(view, ~p"/orders/#{sale.order.id}")
      assert flash["info"] == "Thank you for your review!"
    end

    test "after an edit, on to the works if one of their reviews can still be changed", %{
      conn: conn
    } do
      sale = completed_order(review_window_over_days())
      review_of_vendor(sale)

      product_review_fixture(%{
        order_id: sale.order.id,
        product_id: sale.product.id,
        reviewer_id: sale.buyer.id
      })

      {:ok, view, _html} =
        live(log_in_user(conn, sale.buyer), ~p"/orders/#{sale.order.id}/review/vendor")

      render_submit(view, "submit", %{})
      assert_redirect(view, ~p"/orders/#{sale.order.id}/review/products")
    end

    test "a new review isn't saved if the window closed while the page was open", %{
      conn: conn
    } do
      sale = completed_order(1)

      {:ok, view, _html} =
        live(log_in_user(conn, sale.buyer), ~p"/orders/#{sale.order.id}/review/vendor")

      close_window(sale.order)
      render_click(view, "set_stars", %{"stars" => "1"})

      assert render_submit(view, "submit", %{}) =~
               "The review window for this order has closed."

      refute Reviews.vendor_review_written?(sale.order.id)
    end

    # Audit C-8 commit B's code review: it used to show the raw field
    # name ("order_id you have already reviewed this order").
    test "a second tab writing the same review gets a plain message", %{conn: conn} do
      sale = completed_order(1)
      conn = log_in_user(conn, sale.buyer)
      {:ok, tab_a, _html} = live(conn, ~p"/orders/#{sale.order.id}/review/vendor")
      {:ok, tab_b, _html} = live(conn, ~p"/orders/#{sale.order.id}/review/vendor")

      render_click(tab_a, "set_stars", %{"stars" => "5"})
      render_submit(tab_a, "submit", %{})

      render_click(tab_b, "set_stars", %{"stars" => "1"})
      html = render_submit(tab_b, "submit", %{})

      assert html =~ "You have already written this review"
      refute html =~ "order_id"
      assert Reviews.get_vendor_review_for_order(sale.order.id).stars == 5
    end

    test "with no review, the page is closed after the review window", %{conn: conn} do
      sale = completed_order(review_window_over_days())

      assert {:error, {:live_redirect, %{flash: %{"info" => message}}}} =
               live(log_in_user(conn, sale.buyer), ~p"/orders/#{sale.order.id}/review/vendor")

      assert message =~ "review window for this order has closed"
    end

    test "a review past its edit window can't be opened", %{conn: conn} do
      sale = completed_order(review_window_over_days())
      sale |> review_of_vendor() |> backdate_submission(Reviews.edit_window_days())

      assert {:error, {:live_redirect, %{to: to, flash: %{"info" => message}}}} =
               live(log_in_user(conn, sale.buyer), ~p"/orders/#{sale.order.id}/review/vendor")

      assert to == ~p"/orders/#{sale.order.id}"
      assert message =~ "can only be changed for"
    end

    test "a new review can be written while the window is open", %{conn: conn} do
      sale = completed_order(1)

      {:ok, _view, html} =
        live(log_in_user(conn, sale.buyer), ~p"/orders/#{sale.order.id}/review/vendor")

      assert html =~ "Rate your experience"
      assert html =~ "You have #{Reviews.review_window_days() - 1} days left"
    end
  end

  describe "the vendor's review of the buyer" do
    test "an existing review can be changed after the review window", %{conn: conn} do
      sale = completed_order(review_window_over_days())
      review = review_of_buyer(sale)

      {:ok, view, html} =
        live(log_in_user(conn, sale.vendor), ~p"/vendor/orders/#{sale.order.id}/review/buyer")

      assert html =~ "Edit your buyer review"
      assert html =~ "You can change this review until"

      render_click(view, "set_stars", %{"stars" => "2"})
      render_submit(view, "submit", %{})

      assert Repo.reload!(review).stars == 2
    end

    test "with no review, the page is closed after the review window", %{conn: conn} do
      sale = completed_order(review_window_over_days())

      assert {:error, {:live_redirect, %{flash: %{"info" => message}}}} =
               live(
                 log_in_user(conn, sale.vendor),
                 ~p"/vendor/orders/#{sale.order.id}/review/buyer"
               )

      assert message =~ "review window for this order has closed"
    end
  end

  describe "the vendor's review of the buyer, window closing" do
    test "a new review isn't saved if the window closed while the page was open", %{
      conn: conn
    } do
      sale = completed_order(1)

      {:ok, view, _html} =
        live(log_in_user(conn, sale.vendor), ~p"/vendor/orders/#{sale.order.id}/review/buyer")

      close_window(sale.order)
      render_click(view, "set_stars", %{"stars" => "1"})

      assert render_submit(view, "submit", %{}) =~
               "The review window for this order has closed."

      refute Reviews.buyer_review_written?(sale.order.id)
    end
  end

  describe "the buyer's reviews of the works" do
    test "after the review window, a work without a review can't be reviewed by a hand-made event",
         %{conn: conn} do
      sale = completed_order(review_window_over_days())

      # One work reviewed (so the page opens), the other not.
      product_review_fixture(%{
        order_id: sale.order.id,
        product_id: sale.product.id,
        reviewer_id: sale.buyer.id
      })

      {:ok, view, _html} =
        live(log_in_user(conn, sale.buyer), ~p"/orders/#{sale.order.id}/review/products")

      other_id = to_string(sale.other_product.id)
      render_click(view, "set_stars", %{"product-id" => other_id, "stars" => "1"})

      assert render_submit(view, "submit_product", %{"product_id" => other_id, "body" => "Bad"}) =~
               "The review window for this order has closed."

      assert Enum.map(Reviews.get_product_reviews_for_order(sale.order.id), fn r ->
               r.product_id
             end) == [sale.product.id]
    end

    test "a new review isn't saved if the window closed while the page was open", %{
      conn: conn
    } do
      sale = completed_order(1)

      {:ok, view, _html} =
        live(log_in_user(conn, sale.buyer), ~p"/orders/#{sale.order.id}/review/products")

      close_window(sale.order)
      product_id = to_string(sale.product.id)
      render_click(view, "set_stars", %{"product-id" => product_id, "stars" => "1"})

      assert render_submit(view, "submit_product", %{"product_id" => product_id, "body" => ""}) =~
               "The review window for this order has closed."

      assert Reviews.get_product_reviews_for_order(sale.order.id) == []
    end

    test "after the review window, a reviewed work can be changed, the other is closed", %{
      conn: conn
    } do
      sale = completed_order(review_window_over_days())

      review =
        product_review_fixture(%{
          order_id: sale.order.id,
          product_id: sale.product.id,
          reviewer_id: sale.buyer.id
        })

      {:ok, view, html} =
        live(log_in_user(conn, sale.buyer), ~p"/orders/#{sale.order.id}/review/products")

      assert html =~ "you can still change the reviews you wrote"
      # The work without a review has no form, only the note.
      refute has_element?(view, "#product-review-form-#{sale.other_product.id}")
      assert html =~ "The review window for this order has closed."

      # The reviewed one can be edited and saved.
      render_click(view, "edit_product", %{"product-id" => to_string(sale.product.id)})

      render_click(view, "set_stars", %{
        "product-id" => to_string(sale.product.id),
        "stars" => "4"
      })

      render_submit(view, "submit_product", %{
        "product_id" => to_string(sale.product.id),
        "body" => "Still lovely"
      })

      assert Repo.reload!(review).stars == 4
    end

    test "after the review window, with nothing to change, the page is closed", %{conn: conn} do
      sale = completed_order(review_window_over_days())

      assert {:error, {:live_redirect, %{flash: %{"info" => message}}}} =
               live(log_in_user(conn, sale.buyer), ~p"/orders/#{sale.order.id}/review/products")

      assert message =~ "review window for this order has closed"
    end
  end

  describe "deleting one's own review on the order page" do
    test "the buyer still sees the vendor's review of them", %{conn: conn} do
      sale = completed_order(1)
      review_of_vendor(sale)
      review_of_buyer(sale)

      {:ok, view, html} = live(log_in_user(conn, sale.buyer), ~p"/orders/#{sale.order.id}")
      assert html =~ "Lovely to deal with"

      html = render_click(view, "delete_vendor_review", %{})
      assert html =~ "Lovely to deal with"

      # Also when the page is opened again.
      {:ok, _view, html} = live(log_in_user(conn, sale.buyer), ~p"/orders/#{sale.order.id}")
      assert html =~ "Lovely to deal with"
      refute html =~ "Submit your review of the vendor first"
    end

    test "the vendor still sees the buyer's review of them", %{conn: conn} do
      sale = completed_order(1)
      sale |> review_of_vendor() |> Ecto.Changeset.change(body: "Great heron") |> Repo.update!()
      review_of_buyer(sale)

      {:ok, view, html} =
        live(log_in_user(conn, sale.vendor), ~p"/vendor/orders/#{sale.order.id}")

      assert html =~ "Great heron"

      html = render_click(view, "delete_buyer_review", %{})
      assert html =~ "Great heron"

      {:ok, _view, html} =
        live(log_in_user(conn, sale.vendor), ~p"/vendor/orders/#{sale.order.id}")

      assert html =~ "Great heron"
      refute html =~ "Submit your review of the buyer first"
    end
  end

  # C-8 commit B's code review: a review an admin deleted can't be
  # written again, and the pages say so instead of offering a form.
  describe "a review an admin deleted" do
    defp remove_as_admin(review, delete_fun) do
      {:ok, removed} = delete_fun.(admin_scope_fixture(), review)
      removed
    end

    test "the buyer's review of the vendor: the order page says so, the review page won't open",
         %{conn: conn} do
      sale = completed_order(1)
      sale |> review_of_vendor() |> remove_as_admin(&Reviews.soft_delete_vendor_review/2)
      conn = log_in_user(conn, sale.buyer)

      {:ok, _view, html} = live(conn, ~p"/orders/#{sale.order.id}")
      assert html =~ "Removed by the site&#39;s team"
      refute html =~ "Leave a review"

      assert {:error, {:live_redirect, %{to: to, flash: %{"info" => message}}}} =
               live(conn, ~p"/orders/#{sale.order.id}/review/vendor")

      assert to == ~p"/orders/#{sale.order.id}"
      assert message =~ "removed by the site's team"
    end

    test "the vendor's review of the buyer: the sale page says so, the review page won't open",
         %{conn: conn} do
      sale = completed_order(1)
      sale |> review_of_buyer() |> remove_as_admin(&Reviews.soft_delete_buyer_review/2)
      conn = log_in_user(conn, sale.vendor)

      {:ok, _view, html} = live(conn, ~p"/vendor/orders/#{sale.order.id}")
      assert html =~ "Removed by the site&#39;s team"
      refute html =~ "Leave a review"

      assert {:error, {:live_redirect, %{to: to, flash: %{"info" => message}}}} =
               live(conn, ~p"/vendor/orders/#{sale.order.id}/review/buyer")

      assert to == ~p"/vendor/orders/#{sale.order.id}"
      assert message =~ "removed by the site's team"
    end

    test "a review of a work: its card says so, the other work can still be reviewed",
         %{conn: conn} do
      sale = completed_order(1)

      product_review_fixture(%{
        order_id: sale.order.id,
        reviewer_id: sale.buyer.id,
        product_id: sale.product.id
      })
      |> remove_as_admin(&Reviews.soft_delete_product_review/2)

      conn = log_in_user(conn, sale.buyer)

      {:ok, view, html} = live(conn, ~p"/orders/#{sale.order.id}/review/products")
      assert html =~ "removed by the site&#39;s team"
      refute has_element?(view, "#product-review-form-#{sale.product.id}")
      assert has_element?(view, "#product-review-form-#{sale.other_product.id}")

      # A hand-made event for it is refused too.
      render_click(view, "set_stars", %{"product-id" => "#{sale.product.id}", "stars" => "5"})

      render_submit(view, "submit_product", %{"product_id" => "#{sale.product.id}"})
      assert Reviews.get_product_reviews_for_order(sale.order.id) == []
    end
  end
end
