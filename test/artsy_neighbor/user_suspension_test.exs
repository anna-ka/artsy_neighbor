defmodule ArtsyNeighbor.UserSuspensionTest do
  @moduledoc """
  Suspending, removing and restoring a user (audit S-8, commit B):
  `Accounts.suspend_user/1`, `soft_delete_user/1`, `restore_user/1`, and
  what a suspended or removed user can no longer do (log in, stay
  logged in, get a log-in link, place an order). See "Suspending,
  removing and restoring a user" in `ArtsyNeighbor.Accounts`.

  The log-in pages themselves are tested in
  `user_session_controller_test.exs`, `login_test.exs` and
  `confirmation_test.exs`; the console commands in
  `release_users_test.exs`.
  """

  use ArtsyNeighbor.DataCase

  alias ArtsyNeighbor.Accounts
  alias ArtsyNeighbor.Accounts.{Scope, User, UserToken}
  alias ArtsyNeighbor.Artists
  alias ArtsyNeighbor.Conversations
  alias ArtsyNeighbor.Conversations.ConversationEvent
  alias ArtsyNeighbor.Orders
  alias ArtsyNeighbor.Products.Product

  import ArtsyNeighbor.AccountsFixtures
  import ArtsyNeighbor.ArtistsFixtures
  import ArtsyNeighbor.ProductsFixtures

  # A :requested order of `buyer` for one work of `artist`, placed
  # through Orders.create_order/4 as on the site.
  defp place_order(buyer, artist) do
    product = product_fixture(artist_id: artist.id)
    {:ok, conversation} = Conversations.find_or_create_conversation(buyer.id, artist.id)

    {:ok, order} =
      Orders.create_order(Scope.for_user(buyer), conversation, [
        %{product: product, quantity: 1}
      ])

    order
  end

  # The body of the order's cancellation message.
  defp cancel_message(order) do
    Repo.one!(
      from(e in ConversationEvent,
        where: e.order_id == ^order.id and e.to_status == "cancelled",
        select: e.body
      )
    )
  end

  # The user behind an artist profile.
  defp owner_of(artist), do: Accounts.get_user!(artist.user_id)

  # Sets a status directly, skipping the functions under test (so the
  # tokens, profile and orders are left as they were).
  defp set_status!(user, status) do
    user |> User.status_changeset(%{status: status}) |> Repo.update!()
  end

  # Makes the database refuse to cancel this one order, so that a step
  # of suspend_user/1 fails. A rule added inside the test's transaction,
  # so it is gone once the test ends (or allow_cancelling!/0 drops it).
  defp refuse_cancelling!(order) do
    Repo.query!(
      "ALTER TABLE orders ADD CONSTRAINT test_refuse_cancelling " <>
        "CHECK (id <> #{order.id} OR status <> 'cancelled')"
    )
  end

  defp allow_cancelling! do
    Repo.query!("ALTER TABLE orders DROP CONSTRAINT test_refuse_cancelling")
  end

  defp token_count(user) do
    Repo.aggregate(from(t in UserToken, where: t.user_id == ^user.id), :count)
  end

  describe "suspend_user/1" do
    test "suspends the account, deletes all its tokens and returns them" do
      user = user_fixture()
      session_token = Accounts.generate_user_session_token(user)
      generate_user_magic_link_token(user)

      assert {:ok, result} = Accounts.suspend_user(user)

      assert result.user.status == :suspended
      assert result.user.status_changed_at != nil
      assert Accounts.get_user!(user.id).status == :suspended
      assert result.artist == nil
      assert result.buyer_orders_cancelled == 0

      assert length(result.tokens) == 2
      assert Enum.any?(result.tokens, fn token -> token.token == session_token end)
      assert token_count(user) == 0
      assert Accounts.get_user_by_session_token(session_token) == nil
    end

    test "hides their artist profile and cancels its open orders, without saying why" do
      artist = artist_fixture()
      available = product_fixture(artist_id: artist.id)
      archived = product_fixture(artist_id: artist.id, status: :archived)
      order = place_order(user_fixture(), artist)

      assert {:ok, result} = Accounts.suspend_user(owner_of(artist))

      assert result.artist.status == :inactive
      assert Artists.get_artist!(artist.id).status == :inactive
      assert Repo.get!(Product, available.id).status == :unavailable
      assert Repo.get!(Product, archived.id).status == :archived

      assert Orders.get_order!(order.id).status == :cancelled

      assert cancel_message(order) =~
               "cancelled the order for some title — CA$#{order.total}, " <>
                 "because there is a problem with the artist's account."
    end

    test "cancels the open orders of an artist profile that was already hidden" do
      artist = artist_fixture()
      order = place_order(user_fixture(), artist)
      {:ok, _} = Artists.deactivate_artist(artist)

      assert {:ok, %{artist: %{status: :inactive}}} = Accounts.suspend_user(owner_of(artist))
      assert Orders.get_order!(order.id).status == :cancelled
    end

    test "cancels their open orders as a buyer, and no one else's" do
      buyer = user_fixture()
      requested = place_order(buyer, artist_fixture())
      confirmed = place_order(buyer, artist_fixture())
      artist = Artists.get_artist!(confirmed.artist_id)
      {:ok, _} = Orders.confirm_order(Scope.for_user(owner_of(artist)), confirmed)
      someone_elses = place_order(user_fixture(), artist)

      assert {:ok, %{buyer_orders_cancelled: 2}} = Accounts.suspend_user(buyer)

      assert Orders.get_order!(requested.id).status == :cancelled
      assert Orders.get_order!(confirmed.id).status == :cancelled
      assert Orders.get_order!(someone_elses.id).status == :requested

      platform = ArtsyNeighbor.platform_name()

      assert cancel_message(requested) ==
               "#{platform} cancelled the order for some title — CA$#{requested.total}, " <>
                 "because there is a problem with the buyer's account."
    end

    test "tells the order's conversation page" do
      buyer = user_fixture()
      order = place_order(buyer, artist_fixture())
      Conversations.subscribe_to_conversation(order.conversation_id)

      {:ok, _} = Accounts.suspend_user(buyer)

      order_id = order.id

      assert_receive {:new_message,
                      %ConversationEvent{order_id: ^order_id, to_status: "cancelled"}}
    end

    test "leaves a removed artist profile as it is" do
      artist = artist_fixture()
      {:ok, _} = Artists.soft_delete_artist(artist)

      assert {:ok, %{artist: %{status: :removed}}} = Accounts.suspend_user(owner_of(artist))
      assert Artists.get_artist!(artist.id).status == :removed
    end

    test "refuses a removed account and changes nothing" do
      user = set_status!(user_fixture(), :removed)
      Accounts.generate_user_session_token(user)

      assert Accounts.suspend_user(user) == {:error, :removed}
      assert Accounts.get_user!(user.id).status == :removed
      assert token_count(user) == 1
    end

    test "decides from the account as it is now, not from the struct passed in" do
      user = user_fixture()
      _removed_meanwhile = set_status!(user, :removed)

      # `user` still says :active.
      assert Accounts.suspend_user(user) == {:error, :removed}
    end

    test "when a later step fails, the account is closed and the tokens still come back" do
      buyer = user_fixture()
      session_token = Accounts.generate_user_session_token(buyer)
      order = place_order(buyer, artist_fixture())
      refuse_cancelling!(order)

      assert {:error, _exception, [%UserToken{token: ^session_token}]} =
               Accounts.suspend_user(buyer)

      assert Accounts.get_user!(buyer.id).status == :suspended
      assert token_count(buyer) == 0
      assert Orders.get_order!(order.id).status == :requested

      # Running it again finishes the job.
      allow_cancelling!()
      assert {:ok, %{buyer_orders_cancelled: 1}} = Accounts.suspend_user(buyer)
      assert Orders.get_order!(order.id).status == :cancelled
    end

    test "can be run again, e.g. to finish after a failed step" do
      buyer = user_fixture()
      place_order(buyer, artist_fixture())
      {:ok, _} = Accounts.suspend_user(buyer)

      assert {:ok, %{buyer_orders_cancelled: 0, tokens: []}} = Accounts.suspend_user(buyer)
      assert Accounts.get_user!(buyer.id).status == :suspended
    end
  end

  describe "soft_delete_user/1" do
    test "removes the account and their artist profile, and cancels the open orders" do
      artist = artist_fixture()
      work = product_fixture(artist_id: artist.id)
      their_sale = place_order(user_fixture(), artist)
      user = owner_of(artist)
      their_purchase = place_order(user, artist_fixture())
      Accounts.generate_user_session_token(user)

      assert {:ok, result} = Accounts.soft_delete_user(user)

      assert result.user.status == :removed
      assert result.artist.status == :removed
      assert result.buyer_orders_cancelled == 1
      assert length(result.tokens) == 1
      assert token_count(user) == 0

      assert Repo.get!(Product, work.id).status == :archived

      assert cancel_message(their_sale) =~
               "because the artist's profile was removed from the site."

      assert cancel_message(their_purchase) =~
               "because there is a problem with the buyer's account."
    end

    test "also removes a suspended account, and its hidden profile" do
      artist = artist_fixture()
      user = owner_of(artist)
      {:ok, _} = Accounts.suspend_user(user)

      assert {:ok, %{user: %{status: :removed}, artist: %{status: :removed}}} =
               Accounts.soft_delete_user(user)
    end
  end

  describe "restore_user/1" do
    test "makes the account active again, and brings back nothing else" do
      artist = artist_fixture()
      order = place_order(user_fixture(), artist)
      user = set_password(owner_of(artist))
      {:ok, _} = Accounts.suspend_user(user)

      assert {:ok, %{user: restored, tokens: []}} = Accounts.restore_user(user)

      assert restored.status == :active
      assert {:ok, _} = Accounts.check_password_login(user.email, valid_user_password())
      assert Artists.get_artist!(artist.id).status == :inactive
      assert Orders.get_order!(order.id).status == :cancelled
    end

    test "also restores a removed account" do
      user = user_fixture()
      {:ok, _} = Accounts.soft_delete_user(user)

      assert {:ok, %{user: %{status: :active}}} = Accounts.restore_user(user)
    end

    test "decides from the account as it is now; refuses one deleted meanwhile" do
      user = user_fixture()
      Repo.delete!(user)

      assert Accounts.restore_user(%{user | status: :suspended}) == {:error, :not_found}
    end

    test "deletes tokens left from before, so an old session doesn't come back" do
      user = set_status!(user_fixture(), :suspended)
      # As if a step of suspend_user/1 had failed before the tokens went.
      old_session = Accounts.generate_user_session_token(user)

      assert {:ok, %{tokens: [_one]}} = Accounts.restore_user(user)
      assert Accounts.get_user_by_session_token(old_session) == nil
    end

    test "refuses an active account" do
      assert Accounts.restore_user(user_fixture()) == {:error, :already_active}
    end
  end

  describe "a suspended or removed user can't log in" do
    test "check_password_login/2 says so only after the right password" do
      user = set_password(user_fixture())
      assert {:ok, %User{}} = Accounts.check_password_login(user.email, valid_user_password())

      for status <- [:suspended, :removed] do
        set_status!(user, status)

        assert Accounts.check_password_login(user.email, valid_user_password()) ==
                 {:error, status}

        assert Accounts.check_password_login(user.email, "wrong password") ==
                 {:error, :invalid_credentials}
      end

      assert Accounts.check_password_login("nobody@example.com", valid_user_password()) ==
               {:error, :invalid_credentials}
    end

    test "nor stay logged in: their session token finds no one" do
      user = user_fixture()
      token = Accounts.generate_user_session_token(user)
      set_status!(user, :suspended)

      assert Accounts.get_user_by_session_token(token) == nil
    end

    test "nor use a log-in link sent before" do
      user = user_fixture()
      {encoded_token, _hashed} = generate_user_magic_link_token(user)
      set_status!(user, :suspended)

      assert Accounts.get_user_by_magic_link_token(encoded_token) == nil
      assert Accounts.login_user_by_magic_link(encoded_token) == {:error, :not_found}
    end

    test "nor get a log-in link: nothing is sent or stored" do
      user = set_status!(user_fixture(), :removed)
      # Making the user sent a confirmation email; only later ones count.
      assert_received {:email, _confirmation}

      assert Accounts.deliver_login_instructions(user, fn token -> "/log-in/#{token}" end) ==
               {:error, :not_active}

      assert token_count(user) == 0
      refute_received {:email, _}
    end
  end

  describe "placing an order" do
    test "is refused for a buyer whose account was suspended after their page opened" do
      buyer = user_fixture()
      # The page's scope, from before the suspension.
      scope = Scope.for_user(buyer)
      artist = artist_fixture()
      product = product_fixture(artist_id: artist.id)
      {:ok, conversation} = Conversations.find_or_create_conversation(buyer.id, artist.id)
      {:ok, _} = Accounts.suspend_user(buyer)

      assert Orders.create_order(scope, conversation, [%{product: product, quantity: 1}]) ==
               {:error, :unauthorized}

      assert Repo.aggregate(Orders.Order, :count) == 0
    end
  end

  describe "the artist profile of a suspended or removed account" do
    test "can't be made public" do
      artist = artist_fixture(status: :inactive)
      artist_image_fixture(artist)
      {:ok, _} = Accounts.suspend_user(owner_of(artist))

      assert Artists.activate_artist(artist) == {:error, :owner_not_active}
      assert Artists.change_status(artist, "active") == {:error, :owner_not_active}
      assert Artists.get_artist!(artist.id).status == :inactive
    end

    test "can't be restored until the account is" do
      artist = artist_fixture()
      user = owner_of(artist)
      {:ok, %{artist: removed}} = Accounts.soft_delete_user(user)

      assert Artists.restore_artist(removed) == {:error, :owner_not_active}

      {:ok, _} = Accounts.restore_user(user)
      assert {:ok, %{status: :inactive}} = Artists.restore_artist(removed)
    end

    test "restore_artist/1 decides from the profile and account as they are now" do
      artist = artist_fixture()
      {:ok, removed} = Artists.soft_delete_artist(artist)

      # The account is removed after the page got its copy of the profile.
      {:ok, _} = Accounts.soft_delete_user(owner_of(artist))
      assert Artists.restore_artist(removed) == {:error, :owner_not_active}

      # A page still showing the profile as removed, after it was
      # restored and made public.
      {:ok, _} = Accounts.restore_user(owner_of(artist))
      {:ok, _} = Artists.restore_artist(removed)
      artist_image_fixture(removed)
      {:ok, _} = Artists.activate_artist(removed)
      assert Artists.restore_artist(removed) == {:error, :already_active}
      assert Artists.get_artist!(artist.id).status == :active
    end

    test "is one buyers are warned about (Artists.warning_for_buyers/1)" do
      artist = artist_fixture()
      user = owner_of(artist)
      with_user = fn -> artist.id |> Artists.get_artist!() |> Repo.preload(:user) end

      assert Artists.warning_for_buyers(with_user.()) == nil

      {:ok, _} = Accounts.suspend_user(user)
      assert Artists.warning_for_buyers(with_user.()) == :account_problem

      {:ok, _} = Accounts.soft_delete_user(user)
      assert Artists.warning_for_buyers(with_user.()) == :profile_removed
    end

    test "a profile without an owner can still be made public" do
      artist = artist_fixture(status: :inactive)
      artist_image_fixture(artist)

      {1, _} =
        Repo.update_all(from(a in Artists.Artist, where: a.id == ^artist.id), set: [user_id: nil])

      assert {:ok, %{status: :active}} = Artists.activate_artist(artist)
    end
  end
end
