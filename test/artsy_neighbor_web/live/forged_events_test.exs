defmodule ArtsyNeighborWeb.ForgedEventsTest do
  @moduledoc """
  Pages that used to crash on a forged event (2026-11-27, left over
  from the code review of "Products takes the scope"): the three review
  steps, the buyer's order page, the admin artist form and the admin
  product page parsed numbers from the browser with
  `String.to_integer/1`, which raises on anything that isn't one.

  The buttons on these pages always send good values, so these tests
  send hand-made events (`render_click/3` with a made-up value), as
  someone editing the page in their browser could. Each page should
  stay up, change nothing, and, for an event it doesn't know or one
  with its fields missing, say "Something went wrong".

  From that change's code review: a number sent as a number, not as
  text ("3" vs 3); review text that isn't text; deleting a vendor
  review that isn't there; the admin artist form's other events; and
  an id in the page's address too big for the database (it gave a 500
  error page; now "not found"). The public product and artist pages'
  photo arrows are checked here too: they parse the index the same way.
  """
  use ArtsyNeighborWeb.ConnCase, async: true

  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest
  import ArtsyNeighbor.AccountsFixtures
  import ArtsyNeighbor.ArtistsFixtures
  import ArtsyNeighbor.ProductsFixtures
  import ArtsyNeighbor.OrdersFixtures, only: [complete_order: 1]
  import ArtsyNeighbor.ReviewsFixtures, only: [product_review_fixture: 1]

  alias ArtsyNeighbor.{Conversations, Orders, Repo}
  alias ArtsyNeighbor.Accounts.{Admin, Scope, User}
  alias ArtsyNeighbor.Artists.ArtistImage
  alias ArtsyNeighbor.Reviews.ProductReview

  # Not a number, a number with letters after it, zero, and a number too
  # big for the database: none of them can be a real id.
  @bad_ids ["abc", "12abc", "0", "99999999999999999999"]
  @bad_stars ["abc", "0", "6", "4.5", "", 4]

  # Review text that isn't text: a map or a list. (A number can't be
  # tried this way: a form change sends its values as text, so 42
  # arrives as "42", which is fine.)
  @bad_bodies [%{"x" => "y"}, ["a", "b"]]

  # An id too big for the database (a bigint).
  @huge_id "99999999999999999999"

  # A completed order of one work, with its buyer and artist.
  defp completed_order do
    buyer = user_fixture()
    artist = artist_fixture()
    product = product_fixture(artist_id: artist.id)
    {:ok, conversation} = Conversations.find_or_create_conversation(buyer.id, artist.id)

    {:ok, order} =
      Orders.create_order(Scope.for_user(buyer), conversation, [
        %{product: product, quantity: 1}
      ])

    order = complete_order(order)
    vendor = Repo.get!(User, artist.user_id)
    %{order: order, buyer: buyer, vendor: vendor, artist: artist, product: product}
  end

  defp log_in_admin(conn) do
    admin = user_fixture()
    Repo.insert!(%Admin{user_id: admin.id})
    log_in_user(conn, admin)
  end

  # Sends an event the page doesn't know, and one it knows with its
  # fields missing: both get the catch-all's message and a log line.
  defp assert_unknown_events_handled(view, known_event) do
    log =
      capture_log(fn ->
        assert render_click(view, "no_such_event", %{}) =~ "Something went wrong"
        assert render_click(view, known_event, %{}) =~ "Something went wrong"
      end)

    assert log =~ "unexpected event \"no_such_event\""
  end

  describe "the buyer's review of the vendor" do
    test "bad stars are ignored; unknown events don't crash the page", %{conn: conn} do
      %{order: order, buyer: buyer} = completed_order()
      {:ok, view, _html} = live(log_in_user(conn, buyer), ~p"/orders/#{order.id}/review/vendor")

      for stars <- @bad_stars do
        render_click(view, "set_stars", %{"stars" => stars})
      end

      # No star was chosen, so the form still asks for one.
      assert render_submit(view, "submit", %{}) =~ "Please choose a star rating"

      assert_unknown_events_handled(view, "set_stars")
    end

    # The character counter shows the length of the text kept.
    test "review text that isn't text keeps what was typed", %{conn: conn} do
      %{order: order, buyer: buyer} = completed_order()
      {:ok, view, _html} = live(log_in_user(conn, buyer), ~p"/orders/#{order.id}/review/vendor")

      render_change(view, "form_changed", %{"body" => "Lovely to meet"})

      for body <- @bad_bodies do
        assert render_change(view, "form_changed", %{"body" => body}) =~ "14/500"
      end
    end
  end

  describe "the vendor's review of the buyer" do
    test "bad stars are ignored; unknown events don't crash the page", %{conn: conn} do
      %{order: order, vendor: vendor} = completed_order()

      {:ok, view, _html} =
        live(log_in_user(conn, vendor), ~p"/vendor/orders/#{order.id}/review/buyer")

      for stars <- @bad_stars do
        render_click(view, "set_stars", %{"stars" => stars})
      end

      assert render_submit(view, "submit", %{}) =~ "Please choose a star rating"

      assert_unknown_events_handled(view, "set_stars")
    end

    # The character counter shows the length of the text kept.
    test "review text that isn't text keeps what was typed", %{conn: conn} do
      %{order: order, vendor: vendor} = completed_order()

      {:ok, view, _html} =
        live(log_in_user(conn, vendor), ~p"/vendor/orders/#{order.id}/review/buyer")

      render_change(view, "form_changed", %{"body" => "Prompt and kind"})

      for body <- @bad_bodies do
        assert render_change(view, "form_changed", %{"body" => body}) =~ "15/500"
      end
    end
  end

  describe "the buyer's reviews of the works" do
    test "bad or foreign product ids and bad stars change nothing", %{conn: conn} do
      %{order: order, buyer: buyer, product: product} = completed_order()
      # A real work, but not one of this order's.
      other_product = product_fixture()

      {:ok, view, _html} =
        live(log_in_user(conn, buyer), ~p"/orders/#{order.id}/review/products")

      for pid <- [to_string(other_product.id) | @bad_ids] do
        render_click(view, "set_stars", %{"product-id" => pid, "stars" => "5"})
        render_click(view, "edit_product", %{"product-id" => pid})
        render_change(view, "form_changed", %{"product_id" => pid, "body" => "Hi"})

        render_submit(view, "submit_product", %{
          "product_id" => pid,
          "stars" => "5",
          "body" => "Forged"
        })
      end

      for stars <- @bad_stars do
        render_click(view, "set_stars", %{"product-id" => to_string(product.id), "stars" => stars})
      end

      # The real work: no star chosen yet, and a bad one in the form
      # doesn't count either.
      html =
        render_submit(view, "submit_product", %{
          "product_id" => to_string(product.id),
          "stars" => "abc",
          "body" => ""
        })

      assert html =~ "Please choose a star rating."
      assert Repo.aggregate(ProductReview, :count) == 0

      assert_unknown_events_handled(view, "set_stars")
    end

    # The character counter shows the length of the text kept.
    test "review text that isn't text keeps what was typed, also on submit", %{conn: conn} do
      %{order: order, buyer: buyer, product: product} = completed_order()
      pid = to_string(product.id)

      {:ok, view, _html} =
        live(log_in_user(conn, buyer), ~p"/orders/#{order.id}/review/products")

      render_change(view, "form_changed", %{"product_id" => pid, "body" => "Beautiful glaze"})

      for body <- @bad_bodies do
        assert render_change(view, "form_changed", %{"product_id" => pid, "body" => body}) =~
                 "15/500"
      end

      render_click(view, "set_stars", %{"product-id" => pid, "stars" => "5"})

      render_submit(view, "submit_product", %{
        "product_id" => pid,
        "body" => %{"x" => "y"}
      })

      # Saved with the text that was typed.
      assert [%ProductReview{body: "Beautiful glaze", stars: 5}] = Repo.all(ProductReview)
    end
  end

  describe "the buyer's order page" do
    test "deleting a review with a bad or foreign product id deletes nothing", %{conn: conn} do
      %{order: order, buyer: buyer, product: product} = completed_order()

      review =
        product_review_fixture(%{
          order_id: order.id,
          reviewer_id: buyer.id,
          product_id: product.id
        })

      other_product = product_fixture()

      {:ok, view, _html} = live(log_in_user(conn, buyer), ~p"/orders/#{order.id}")

      for pid <- [to_string(other_product.id) | @bad_ids] do
        assert render_click(view, "delete_product_review", %{"product-id" => pid}) =~
                 "Could not delete the review"
      end

      assert Repo.get!(ProductReview, review.id).status == :active

      assert_unknown_events_handled(view, "delete_product_review")
    end

    test "deleting a vendor review when there is none says it couldn't", %{conn: conn} do
      %{order: order, buyer: buyer} = completed_order()
      {:ok, view, _html} = live(log_in_user(conn, buyer), ~p"/orders/#{order.id}")

      assert render_click(view, "delete_vendor_review", %{}) =~ "Could not delete the review"
    end
  end

  describe "the vendor's sale page" do
    test "deleting a buyer review when there is none says it couldn't; unknown events don't crash",
         %{conn: conn} do
      %{order: order, vendor: vendor} = completed_order()
      {:ok, view, _html} = live(log_in_user(conn, vendor), ~p"/vendor/orders/#{order.id}")

      assert render_click(view, "delete_buyer_review", %{}) =~ "Could not delete the review"

      log =
        capture_log(fn ->
          assert render_click(view, "no_such_event", %{}) =~ "Something went wrong"
        end)

      assert log =~ "unexpected event \"no_such_event\""
    end
  end

  describe "the admin artist form" do
    test "photo buttons with a bad or foreign photo id change nothing", %{conn: conn} do
      artist = artist_fixture()
      image = artist_image_fixture(artist)
      # Another artist's photo: the form only acts on this profile's.
      other_image = artist_image_fixture(artist_fixture())

      {:ok, view, _html} = live(log_in_admin(conn), ~p"/admin/artists/#{artist}/edit")

      for id <- [to_string(other_image.id) | @bad_ids] do
        render_click(view, "move_image_up", %{"imageid" => id})
        render_click(view, "move_image_down", %{"imageid" => id})
        render_click(view, "delete_image", %{"imageid" => id})
      end

      assert Repo.get(ArtistImage, image.id)
      assert Repo.get(ArtistImage, other_image.id)

      assert_unknown_events_handled(view, "delete_image")
    end

    test "removing an upload that isn't there, and fields that aren't a map", %{conn: conn} do
      artist = artist_fixture()
      {:ok, view, _html} = live(log_in_admin(conn), ~p"/admin/artists/#{artist}/edit")

      # Phoenix's cancel_upload/3 raises on an unknown ref.
      render_click(view, "cancel_upload", %{"ref" => "not-a-photo"})

      capture_log(fn ->
        assert render_change(view, "validate", %{"artist" => "x"}) =~ "Something went wrong"
        assert render_submit(view, "save", %{"artist" => "x"}) =~ "Something went wrong"
      end)

      assert render(view) =~ artist.nickname
    end
  end

  describe "the admin product page" do
    test "photo arrows and a bad index don't crash it, even with no photos", %{conn: conn} do
      # No photos: the arrows used to divide by zero.
      product = product_fixture()
      {:ok, view, _html} = live(log_in_admin(conn), ~p"/admin/products/#{product.id}")

      render_click(view, "next_image", %{})
      render_click(view, "prev_image", %{})

      for index <- ["abc", "-1", "7", ""] do
        render_click(view, "select_image", %{"index" => index})
      end

      assert render(view) =~ product.title

      assert_unknown_events_handled(view, "select_image")
    end

    test "with photos, a forged index wraps around instead of showing nothing", %{conn: conn} do
      product = product_fixture()
      product_image_fixture(product_id: product.id, path: "/images/first.jpg", position: 1)
      product_image_fixture(product_id: product.id, path: "/images/second.jpg", position: 2)

      {:ok, view, _html} = live(log_in_admin(conn), ~p"/admin/products/#{product.id}")

      # Index 3 of two photos is the second one (3 mod 2 = 1).
      assert render_click(view, "select_image", %{"index" => "3"}) =~ "/images/second.jpg"

      # A number sent as a number shows the first photo.
      assert render_click(view, "select_image", %{"index" => 3}) =~ "/images/first.jpg"
    end

    test "a bad id in the address says the product wasn't found", %{conn: conn} do
      conn = log_in_admin(conn)

      for id <- ["abc", @huge_id] do
        assert {:error, {:live_redirect, %{flash: %{"error" => "Product not found."}}}} =
                 live(conn, ~p"/admin/products/#{id}")
      end
    end
  end

  describe "the public product and artist pages' photo arrows" do
    test "a number sent as a number shows the first photo", %{conn: conn} do
      artist = artist_fixture()
      product = product_fixture(artist_id: artist.id)

      {:ok, view, _html} = live(conn, ~p"/products/#{product}")
      render_click(view, "show_photo", %{"index" => 3})
      assert render(view) =~ product.title

      artist_image_fixture(artist)
      {:ok, view, _html} = live(conn, ~p"/artists/#{artist}")
      render_click(view, "show_photo", %{"index" => 3})
      assert render(view) =~ artist.nickname
    end
  end

  describe "an id in the address too big for the database" do
    test "gives the not-found page, not a 500 error", %{conn: conn} do
      buyer_conn = log_in_user(conn, user_fixture())
      %{vendor: vendor} = completed_order()
      vendor_conn = log_in_user(conn, vendor)

      for path <- [
            "/orders/#{@huge_id}",
            "/orders/#{@huge_id}/review/vendor",
            "/orders/#{@huge_id}/review/products"
          ] do
        assert_error_sent 404, fn -> get(buyer_conn, path) end
      end

      for path <- [
            "/vendor/orders/#{@huge_id}",
            "/vendor/orders/abc",
            "/vendor/orders/#{@huge_id}/review/buyer"
          ] do
        assert_error_sent 404, fn -> get(vendor_conn, path) end
      end

      assert_error_sent 404, fn -> get(log_in_admin(conn), "/admin/artists/#{@huge_id}/edit") end
    end
  end
end
