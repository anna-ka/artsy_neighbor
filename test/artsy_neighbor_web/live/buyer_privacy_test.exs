defmodule ArtsyNeighborWeb.BuyerPrivacyTest do
  # Audit S-7: vendors see a buyer's username, never their email
  # address. The email stays for the platform's own use (log-in links,
  # the buyer's own notices).
  use ArtsyNeighborWeb.ConnCase

  import Phoenix.LiveViewTest
  import ArtsyNeighbor.AccountsFixtures
  import ArtsyNeighbor.ArtistsFixtures
  import ArtsyNeighbor.ProductsFixtures

  alias ArtsyNeighbor.Accounts.Scope
  alias ArtsyNeighbor.Accounts.User
  alias ArtsyNeighbor.Conversations
  alias ArtsyNeighbor.Orders
  alias ArtsyNeighbor.Repo

  # A real order from a new buyer to a new artist, made the way the
  # site makes it.
  defp new_order do
    buyer = user_fixture()
    artist = artist_fixture()
    vendor_user = Repo.get!(User, artist.user_id)
    product = product_fixture(artist_id: artist.id)
    {:ok, conversation} = Conversations.find_or_create_conversation(buyer.id, artist.id)

    {:ok, order} =
      Orders.create_order(Scope.for_user(buyer), conversation, [
        %{product: product, quantity: 1}
      ])

    %{order: order, buyer: buyer, vendor_user: vendor_user}
  end

  describe "vendor pages" do
    test "the dashboard names the buyer by username", %{conn: conn} do
      %{buyer: buyer, vendor_user: vendor_user} = new_order()

      {:ok, _live, html} = conn |> log_in_user(vendor_user) |> live(~p"/vendor")

      assert html =~ buyer.username
      refute html =~ buyer.email
    end

    test "the sales list names the buyer by username", %{conn: conn} do
      %{buyer: buyer, vendor_user: vendor_user} = new_order()

      {:ok, _live, html} = conn |> log_in_user(vendor_user) |> live(~p"/vendor/orders")

      assert html =~ buyer.username
      refute html =~ buyer.email
    end

    test "the sale page names the buyer by username, in the title too", %{conn: conn} do
      %{order: order, buyer: buyer, vendor_user: vendor_user} = new_order()

      {:ok, live, html} =
        conn |> log_in_user(vendor_user) |> live(~p"/vendor/orders/#{order.id}")

      assert html =~ "Sale to #{buyer.username}"
      refute html =~ buyer.email
      assert page_title(live) =~ buyer.username
    end
  end

  describe "the review request sent when an order is completed" do
    test "the vendor's email names the buyer by username" do
      %{order: order, buyer: buyer, vendor_user: vendor_user} = new_order()

      {:ok, _confirmed} = Orders.confirm_order(Scope.for_user(vendor_user), order)
      confirmed = Orders.get_order!(order.id)

      {:ok, _completed} =
        Orders.complete_pickup(Scope.for_user(buyer), confirmed, confirmed.complete_token)

      assert_received {:email, %Swoosh.Email{subject: "Order complete" <> _} = email}
      assert email.to == [{"", vendor_user.email}]
      assert email.text_body =~ "Your order with #{buyer.username} is now complete"
      refute email.text_body =~ buyer.email
    end

    test "each email goes to the person's address as it is now, not as it was at ordering" do
      %{order: order, buyer: buyer, vendor_user: vendor_user} = new_order()
      {:ok, _confirmed} = Orders.confirm_order(Scope.for_user(vendor_user), order)
      confirmed = Orders.get_order!(order.id)

      # Both change their address after the order was placed.
      buyer = buyer |> Ecto.Changeset.change(email: "new-buyer@example.com") |> Repo.update!()

      vendor_user
      |> Ecto.Changeset.change(email: "new-vendor@example.com")
      |> Repo.update!()

      {:ok, _completed} =
        Orders.complete_pickup(Scope.for_user(buyer), confirmed, confirmed.complete_token)

      assert_received {:email, %Swoosh.Email{to: [{"", "new-buyer@example.com"}]}}
      assert_received {:email, %Swoosh.Email{to: [{"", "new-vendor@example.com"}]}}
    end
  end
end
