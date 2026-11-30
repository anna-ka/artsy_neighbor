defmodule ArtsyNeighborWeb.ForgedFormFieldsTest do
  @moduledoc """
  Forms whose `"validate"` or `"save"` event crashed when its fields
  weren't a map (left over from the review of the `String.to_integer`
  pages, 2026-11-27). A form always sends its fields as a map
  (`%{"product" => %{"title" => ...}}`); a hand-made event, sent by
  someone editing the page in their browser, can send text, a list or
  nothing instead (`%{"product" => "x"}`), or a map or a list as one
  field's value.

  Each form should stay up and save nothing. A wrong shape for the
  whole form, or an event the page doesn't know, says "Something went
  wrong". A wrong value inside the fields (a map where text belongs)
  used to crash the page when the form put it back into its box; it is
  now dropped (`Params.form_fields/1`), as if the field hadn't been
  sent. So are null characters in text, which Postgres refuses: the
  save crashed.

  The events are sent with `render_hook/3`, which sends the value as it
  is, as a forged event from a browser would; `render_change/3` and
  `render_submit/3` would first turn it into form data.
  """
  use ArtsyNeighborWeb.ConnCase, async: true

  # The pages log each forged event (by name only); kept out of the
  # test output.
  @moduletag capture_log: true

  import Phoenix.LiveViewTest

  import ArtsyNeighbor.AccountsFixtures,
    only: [user_fixture: 0, unconfirmed_user_fixture: 0, extract_user_token: 1]

  import ArtsyNeighbor.ArtistsFixtures, only: [artist_fixture: 1]
  import ArtsyNeighbor.CategoriesFixtures, only: [category_fixture: 0]
  import ArtsyNeighbor.ProductsFixtures, only: [product_fixture: 1]

  alias ArtsyNeighbor.Accounts
  alias ArtsyNeighbor.Accounts.Scope
  alias ArtsyNeighbor.Conversations
  alias ArtsyNeighbor.Orders
  alias ArtsyNeighbor.Accounts.{Admin, User}
  alias ArtsyNeighbor.Artists.Artist
  alias ArtsyNeighbor.Categories.Category
  alias ArtsyNeighbor.Products.{Product, ProductCollection}
  alias ArtsyNeighbor.Repo

  @went_wrong "Something went wrong"

  # Wrong shapes for the whole form's fields.
  @bad_forms ["x", ["a"], nil, 12]

  # Wrong values for one field inside the form.
  @bad_values [%{"a" => "b"}, ["a"], [%{"a" => 1, "b" => 2}]]

  # Every table that a form could write to, counted before and after.
  defp row_counts do
    for schema <- [Product, ProductCollection, Category, User, Artist], into: %{} do
      {schema, Repo.aggregate(schema, :count)}
    end
  end

  # Sends every bad shape to `event` on the page at `path`, as the
  # fields of `form_name` (and, inside a good map, as the value of
  # `field`), and checks that the page stays up and nothing is saved.
  defp assert_forged_fields_ignored(conn, path, event, form_name, field) do
    {:ok, view, _html} = live(conn, path)
    before = row_counts()

    for bad <- @bad_forms do
      html = render_hook(view, event, %{form_name => bad})
      assert html =~ @went_wrong, "expected a message for #{event} with #{inspect(bad)}"
    end

    # The form's fields missing altogether.
    assert render_hook(view, event, %{}) =~ @went_wrong

    # A bad value inside the fields is dropped. The page either stays up
    # or, on an edit page's "save" (the record saved with nothing
    # changed), goes back to its list; then it is opened again.
    Enum.reduce(@bad_values, view, fn bad, view ->
      case render_hook(view, event, %{form_name => %{field => bad}}) do
        html when is_binary(html) ->
          assert render(view)
          view

        {:error, {redirect, _details}} when redirect in [:live_redirect, :redirect] ->
          {:ok, view, _html} = live(conn, path)
          view
      end
    end)

    assert row_counts() == before, "#{event} on #{path} saved something"
  end

  defp log_in_vendor(conn) do
    artist = artist_fixture(%{onboarding_complete: true})
    {log_in_user(conn, Accounts.get_user!(artist.user_id)), artist}
  end

  defp log_in_admin(conn) do
    admin = user_fixture()
    Repo.insert!(%Admin{user_id: admin.id})
    log_in_user(conn, admin)
  end

  describe "vendor product form" do
    test "new: validate and save", %{conn: conn} do
      {conn, _artist} = log_in_vendor(conn)

      for event <- ["validate", "save"] do
        assert_forged_fields_ignored(conn, ~p"/vendor/products/new", event, "product", "title")
      end
    end

    test "edit: validate and save", %{conn: conn} do
      {conn, artist} = log_in_vendor(conn)
      product = product_fixture(%{artist_id: artist.id})

      for event <- ["validate", "save"] do
        path = ~p"/vendor/products/#{product}/edit"
        assert_forged_fields_ignored(conn, path, event, "product", "title")
      end
    end

    test "a new collection's name that isn't text", %{conn: conn} do
      {conn, _artist} = log_in_vendor(conn)
      {:ok, view, _html} = live(conn, ~p"/vendor/products/new")
      before = row_counts()

      for bad <- @bad_values ++ [nil] do
        assert render_hook(view, "save_new_collection", %{"name" => bad}) =~ @went_wrong
      end

      assert render_hook(view, "save_new_collection", %{}) =~ @went_wrong
      assert row_counts() == before
    end

    test "a choice of save button that isn't text", %{conn: conn} do
      {conn, _artist} = log_in_vendor(conn)
      {:ok, view, _html} = live(conn, ~p"/vendor/products/new")

      # The fields are fine but have no title, so nothing is saved.
      for bad <- @bad_values do
        params = %{"product" => %{"price" => "10"}, "save_action" => bad}
        render_hook(view, "save", params)
        assert render(view)
      end
    end
  end

  # Before the last step, "save" (Enter in a field) means "Next" and
  # doesn't read the event's fields at all, so only "validate" is sent
  # there; the last step's "save" is checked on its own.
  describe "vendor profile form" do
    test "edit: validate", %{conn: conn} do
      {conn, _artist} = log_in_vendor(conn)

      assert_forged_fields_ignored(
        conn,
        ~p"/vendor/profile/edit",
        "validate",
        "artist",
        "nickname"
      )
    end

    test "new (step 1): validate", %{conn: conn} do
      conn = log_in_user(conn, user_fixture())

      assert_forged_fields_ignored(
        conn,
        ~p"/vendor/profile/new",
        "validate",
        "artist",
        "nickname"
      )
    end

    test "last step: save with fields that aren't a map", %{conn: conn} do
      artist = artist_fixture(%{onboarding_step: 2, onboarding_complete: false})
      conn = log_in_user(conn, Accounts.get_user!(artist.user_id))
      {:ok, view, _html} = live(conn, ~p"/vendor/profile/edit")

      for bad <- @bad_forms do
        assert render_hook(view, "save", %{"artist" => bad}) =~ @went_wrong
      end

      assert Repo.get!(Artist, artist.id).onboarding_complete == false

      # The last step has no fields of its own: a save without any is the
      # real one, and finishes the profile.
      render_hook(view, "save", %{})
      assert Repo.get!(Artist, artist.id).onboarding_complete == true
    end
  end

  describe "vendor collection form" do
    test "new: validate and save", %{conn: conn} do
      {conn, _artist} = log_in_vendor(conn)

      for event <- ["validate", "save"] do
        path = ~p"/vendor/collections/new"
        assert_forged_fields_ignored(conn, path, event, "product_collection", "name")
      end
    end
  end

  describe "admin product form" do
    test "new: validate, save and choosing an artist", %{conn: conn} do
      conn = log_in_admin(conn)

      for event <- ["validate", "save", "artist_changed"] do
        assert_forged_fields_ignored(conn, ~p"/admin/products/new", event, "product", "title")
      end
    end

    test "choosing an artist keeps what was typed", %{conn: conn} do
      conn = log_in_admin(conn)
      artist = artist_fixture(%{})
      {:ok, view, _html} = live(conn, ~p"/admin/products/new")

      # The artist select sends the whole form, as the browser does.
      html =
        render_hook(view, "artist_changed", %{
          "product" => %{
            "title" => "Crow with Stones",
            "price" => "640",
            "artist_id" => "#{artist.id}"
          }
        })

      assert html =~ "Crow with Stones"
      assert html =~ "640"
    end

    test "an edit address with an id that can't be real gives the not-found page",
         %{conn: conn} do
      conn = log_in_admin(conn)

      for bad <- ["abc", "99999999999999999999"] do
        assert_raise ArtsyNeighborWeb.Params.NotFoundError, fn ->
          live(conn, "/admin/products/#{bad}/edit")
        end
      end
    end

    test "choosing an artist that isn't an id", %{conn: conn} do
      conn = log_in_admin(conn)
      {:ok, view, _html} = live(conn, ~p"/admin/products/new")

      for bad <- @bad_values do
        render_hook(view, "artist_changed", %{"product" => %{"artist_id" => bad}})
        assert render(view)
      end
    end
  end

  describe "admin artist form" do
    test "new: validate and save", %{conn: conn} do
      conn = log_in_admin(conn)

      for event <- ["validate", "save"] do
        assert_forged_fields_ignored(conn, ~p"/admin/artists/new", event, "artist", "nickname")
      end
    end
  end

  describe "admin category form" do
    test "new: validate and save", %{conn: conn} do
      conn = log_in_admin(conn)

      for event <- ["validate", "save"] do
        assert_forged_fields_ignored(conn, ~p"/admin/categories/new", event, "category", "name")
      end
    end

    test "edit: validate and save", %{conn: conn} do
      conn = log_in_admin(conn)
      category = category_fixture()

      for event <- ["validate", "save"] do
        path = ~p"/admin/categories/#{category}/edit"
        assert_forged_fields_ignored(conn, path, event, "category", "name")
      end
    end
  end

  describe "null characters in text" do
    test "are taken out before saving", %{conn: conn} do
      {conn, artist} = log_in_vendor(conn)
      {:ok, view, _html} = live(conn, ~p"/vendor/collections/new")

      render_hook(view, "save", %{"product_collection" => %{"name" => "Sea" <> <<0>> <> "scapes"}})

      assert Repo.get_by(ProductCollection, artist_id: artist.id, name: "Seascapes")
    end

    test "in a new collection's name on the product form", %{conn: conn} do
      {conn, artist} = log_in_vendor(conn)
      {:ok, view, _html} = live(conn, ~p"/vendor/products/new")

      render_hook(view, "save_new_collection", %{"name" => "Bir" <> <<0>> <> "ds"})

      assert Repo.get_by(ProductCollection, artist_id: artist.id, name: "Birds")
    end
  end

  describe "log-in page" do
    test "an emailed link asked for with an email that isn't text", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/users/log-in")

      for bad <- @bad_forms ++ [%{}, %{"email" => %{"a" => "b"}}, %{"email" => ["a@b.c"]}] do
        assert render_hook(view, "submit_magic", %{"user" => bad}) =~ @went_wrong
      end
    end

    test "a null character in the email is taken out, not sent to the database",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/users/log-in")

      result =
        render_hook(view, "submit_magic", %{"user" => %{"email" => "a" <> <<0>> <> "@b.c"}})

      # The usual answer: back to the log-in page with "If your email is
      # in our system ...".
      assert {:error, {:live_redirect, %{to: "/users/log-in"}}} = result
    end
  end

  describe "settings page" do
    test "the email and password forms with fields that aren't a map", %{conn: conn} do
      user = user_fixture()
      conn = log_in_user(conn, user)

      for event <- ["validate_email", "update_email", "validate_password", "update_password"] do
        assert_forged_fields_ignored(conn, ~p"/users/settings", event, "user", "email")
      end

      assert Repo.get!(User, user.id).email == user.email
    end
  end

  describe "confirmation page" do
    test "submit with fields that aren't a map", %{conn: conn} do
      user = unconfirmed_user_fixture()
      token = extract_user_token(fn url -> Accounts.deliver_login_instructions(user, url) end)
      {:ok, view, _html} = live(conn, ~p"/users/log-in/#{token}")

      for bad <- @bad_forms do
        assert render_hook(view, "submit", %{"user" => bad}) =~ @went_wrong
      end

      # A map inside a field is dropped rather than put back into the form.
      render_hook(view, "submit", %{"user" => %{"token" => %{"a" => "b"}}})
    end
  end

  describe "conversation page" do
    setup do
      buyer = user_fixture()
      artist = artist_fixture(%{})
      product = product_fixture(%{artist_id: artist.id})
      {:ok, conv} = Conversations.find_or_create_conversation(buyer.id, artist.id)

      {:ok, order} =
        Orders.create_order(Scope.for_user(buyer), conv, [%{product: product, quantity: 1}])

      vendor_user = Accounts.get_user!(artist.user_id)

      {:ok, order} =
        Orders.confirm_order(Scope.for_user(vendor_user), Orders.get_order!(order.id))

      %{buyer: buyer, vendor_user: vendor_user, conv: conv, order: order}
    end

    test "the message box with fields that aren't a map", %{conn: conn, buyer: buyer, conv: conv} do
      conn = log_in_user(conn, buyer)
      {:ok, view, _html} = live(conn, ~p"/messages/#{conv.id}")

      for bad <- @bad_forms do
        assert render_hook(view, "validate_msg", %{"conversation_event" => bad}) =~ @went_wrong
        assert render_hook(view, "post_msg", %{"conversation_event" => bad}) =~ @went_wrong
      end

      for bad <- @bad_values do
        render_hook(view, "validate_msg", %{"conversation_event" => %{"body" => bad}})

        assert render_hook(view, "post_msg", %{"conversation_event" => %{"body" => bad}}) =~
                 @went_wrong
      end
    end

    test "the pick-up form with fields that aren't a map, or a list as a field",
         %{conn: conn, vendor_user: vendor_user, conv: conv, order: order} do
      conn = log_in_user(conn, vendor_user)
      {:ok, view, _html} = live(conn, ~p"/messages/#{conv.id}")

      for bad <- @bad_forms do
        assert render_hook(view, "submit_schedule", %{"schedule" => bad}) =~ @went_wrong
      end

      # A list as the address: read as no address, which the form refuses.
      html =
        render_hook(view, "submit_schedule", %{
          "schedule" => %{"order_id" => "#{order.id}", "address" => ["Somewhere"]}
        })

      assert html =~ "Pick-up address is required."

      # An address of only a null character is no address either: the
      # page takes it out (Params.form_fields/1) before checking.
      html =
        render_hook(view, "submit_schedule", %{
          "schedule" => %{"order_id" => "#{order.id}", "address" => <<0>>}
        })

      assert html =~ "Pick-up address is required."
      assert Orders.get_order!(order.id).pickup_scheduled_at == nil
    end
  end

  describe "registration" do
    test "validate and save", %{conn: conn} do
      for event <- ["validate", "save"] do
        assert_forged_fields_ignored(conn, ~p"/users/register", event, "user", "email")
      end
    end
  end

  describe "an artist's page" do
    test "Send message from a logged-out visitor", %{conn: conn} do
      product = product_fixture(%{title: "Crow with Stones"})
      {:ok, view, _html} = live(conn, ~p"/artists/#{product.artist_id}/contact")

      assert render_hook(view, "message_artist", %{}) =~ "Please log in first."
    end

    test "a collection chip without an id", %{conn: conn} do
      product = product_fixture(%{title: "Crow with Stones"})
      {:ok, view, _html} = live(conn, ~p"/artists/#{product.artist_id}/store")

      assert render_hook(view, "choose_collection", %{}) =~ @went_wrong
      assert render(view) =~ product.title
    end
  end
end
