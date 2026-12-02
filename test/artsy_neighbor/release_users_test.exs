defmodule ArtsyNeighbor.ReleaseUsersTest do
  @moduledoc """
  The console commands for suspending, removing and restoring a user
  (`ArtsyNeighbor.Release.suspend_user/1`, `remove_user/1`,
  `restore_user/1`; `docs/deploy.md` section 6). What the `Accounts`
  functions behind them do is tested in `user_suspension_test.exs`;
  here, that the commands find the user by email, close their open
  pages, and say what they did.
  """

  use ArtsyNeighbor.DataCase

  import ExUnit.CaptureIO
  import ArtsyNeighbor.AccountsFixtures
  import ArtsyNeighbor.ArtistsFixtures
  import ArtsyNeighbor.ProductsFixtures

  alias ArtsyNeighbor.Accounts
  alias ArtsyNeighbor.Accounts.Scope
  alias ArtsyNeighbor.Artists
  alias ArtsyNeighbor.Conversations
  alias ArtsyNeighbor.Orders
  alias ArtsyNeighbor.Release

  # with_io/1 (ExUnit.CaptureIO) runs a command and returns
  # {its result, what it printed}.

  # Listens for the "disconnect" an open page of this session gets
  # (UserAuth.disconnect_sessions/1).
  # An open order of this buyer.
  defp order_of(buyer) do
    artist = artist_fixture()
    product = product_fixture(artist_id: artist.id)
    {:ok, conversation} = Conversations.find_or_create_conversation(buyer.id, artist.id)

    {:ok, order} =
      Orders.create_order(Scope.for_user(buyer), conversation, [
        %{product: product, quantity: 1}
      ])

    order
  end

  defp listen_to_session(token) do
    ArtsyNeighborWeb.Endpoint.subscribe("users_sessions:#{Base.url_encode64(token)}")
  end

  test "suspend_user/1 suspends, closes the open pages, and says what it did" do
    artist = artist_fixture()
    user = Accounts.get_user!(artist.user_id)
    token = Accounts.generate_user_session_token(user)
    listen_to_session(token)

    {result, output} = with_io(fn -> Release.suspend_user(user.email) end)

    assert result == :ok
    assert Accounts.get_user!(user.id).status == :suspended
    assert_receive %Phoenix.Socket.Broadcast{event: "disconnect"}

    assert output =~ "User #{user.username} (id #{user.id}, #{user.email}): status active."
    assert output =~ "Now suspended: logged out everywhere, can't log in."
    assert output =~ "Artist profile #{inspect(artist.nickname)} (id #{artist.id}): now inactive"
    assert output =~ "Open orders as a buyer cancelled: 0."
  end

  test "remove_user/1 removes the account and the profile" do
    artist = artist_fixture()
    user = Accounts.get_user!(artist.user_id)

    {result, output} = with_io(fn -> Release.remove_user(user.email) end)

    assert result == :ok
    assert Accounts.get_user!(user.id).status == :removed
    assert Artists.get_artist!(artist.id).status == :removed
    assert output =~ "Now removed"
    assert output =~ "now removed; its open orders are cancelled."
  end

  test "restore_user/1 restores only the account, and says what stays" do
    artist = artist_fixture()
    user = Accounts.get_user!(artist.user_id)
    {:ok, _} = Accounts.suspend_user(user)

    {result, output} = with_io(fn -> Release.restore_user(user.email) end)

    assert result == :ok
    assert Accounts.get_user!(user.id).status == :active
    assert output =~ "was suspended, now active; can log in again."
    assert output =~ "stays inactive"
  end

  test "a user without an artist profile" do
    user = user_fixture()

    {:ok, output} = with_io(fn -> Release.suspend_user(user.email) end)

    assert output =~ "No artist profile."
  end

  test "an unknown email changes nothing" do
    {result, output} = with_io(fn -> Release.suspend_user("nobody@example.com") end)

    assert result == {:error, :no_such_email}
    assert output =~ ~s(No user with the email "nobody@example.com". Nothing done.)
  end

  test "when a later step fails, it still closes the open pages and says to run it again" do
    buyer = user_fixture()
    token = Accounts.generate_user_session_token(buyer)
    listen_to_session(token)
    order = order_of(buyer)

    Repo.query!(
      "ALTER TABLE orders ADD CONSTRAINT test_refuse_cancelling " <>
        "CHECK (id <> #{order.id} OR status <> 'cancelled')"
    )

    {result, output} = with_io(fn -> Release.suspend_user(buyer.email) end)

    assert {:error, _exception} = result
    assert_receive %Phoenix.Socket.Broadcast{event: "disconnect"}

    assert output =~
             "The account is closed and logged out everywhere, but not everything is done."

    assert output =~ "Run the same command again to finish the job."
  end

  test "suspending a removed account, or restoring an active one, is refused with a reason" do
    removed = user_fixture()
    {:ok, _} = Accounts.soft_delete_user(removed)
    active = user_fixture()

    {result, output} = with_io(fn -> Release.suspend_user(removed.email) end)
    assert result == {:error, :removed}
    assert output =~ "Nothing done: the account is removed."
    assert Accounts.get_user!(removed.id).status == :removed

    {result, output} = with_io(fn -> Release.restore_user(active.email) end)
    assert result == {:error, :already_active}
    assert output =~ "Nothing done: #{active.email} is already active."
  end
end
