defmodule ArtsyNeighborWeb.UnreadBadgeTest do
  # The header's red dot: UserAuth's :load_unread_badge hook, on pages
  # other than the inbox (the inbox's own dots: conversation_live/index_test).
  # The hook handles the inbox topic's messages itself and stops them, so
  # pages need no handle_info clauses for them.
  use ArtsyNeighborWeb.ConnCase

  import Phoenix.LiveViewTest
  import ArtsyNeighbor.AccountsFixtures
  import ArtsyNeighbor.ArtistsFixtures

  alias ArtsyNeighbor.Conversations
  alias ArtsyNeighbor.Conversations.Conversation
  alias ArtsyNeighbor.Conversations.ConversationEvent
  alias ArtsyNeighbor.Repo

  # A conversation row with the given timestamps, inserted directly (no
  # broadcasts).
  defp insert_conversation(buyer_id, artist_id, attrs) do
    %Conversation{}
    |> Conversation.changeset(%{buyer_id: buyer_id, artist_id: artist_id})
    |> Ecto.Changeset.change(attrs)
    |> Repo.insert!()
  end

  # What the inbox topic carries when someone posts: only conversation_id
  # matters to the hook.
  defp message_event(conversation_id) do
    %ConversationEvent{
      id: 9_999_999,
      conversation_id: conversation_id,
      event_type: :message,
      actor_type: :vendor,
      body: "Hello"
    }
  end

  # Read for the buyer: the last event came before their read time.
  defp read_conversation(buyer, artist) do
    insert_conversation(buyer.id, artist.id, %{
      last_event_at: ~U[2026-04-10 10:00:00.000000Z],
      buyer_last_read_at: ~U[2026-04-10 11:00:00.000000Z]
    })
  end

  setup do
    buyer = user_fixture()
    artist = artist_fixture()
    %{buyer: buyer, artist: artist}
  end

  test "a page without handle_info of its own gets the dot from a new message",
       %{conn: conn, buyer: buyer, artist: artist} do
    conversation = read_conversation(buyer, artist)
    {:ok, lv, _html} = conn |> log_in_user(buyer) |> live(~p"/")
    refute has_element?(lv, ".header-dot-unread")

    send(lv.pid, {:conversation_updated, message_event(conversation.id)})

    assert has_element?(lv, ".header-dot-unread")
  end

  test "the conversation page (which has its own handle_info) gets the dot from another conversation",
       %{conn: conn, buyer: buyer, artist: artist} do
    open_conversation = read_conversation(buyer, artist)
    other_conversation = read_conversation(buyer, artist_fixture())

    {:ok, lv, _html} =
      conn |> log_in_user(buyer) |> live(~p"/messages/#{open_conversation.id}")

    refute has_element?(lv, ".header-dot-unread")

    send(lv.pid, {:conversation_updated, message_event(other_conversation.id)})

    assert has_element?(lv, ".header-dot-unread")
  end

  test "a message in the conversation being viewed is marked read, and no dot appears",
       %{conn: conn, buyer: buyer, artist: artist} do
    conversation = read_conversation(buyer, artist)

    {:ok, lv, _html} =
      conn |> log_in_user(buyer) |> live(~p"/messages/#{conversation.id}")

    # Something new arrives after the buyer opened it: unread in the
    # database (no read time) until the hook marks it.
    Repo.update_all(Conversation, set: [buyer_last_read_at: nil])

    send(lv.pid, {:conversation_updated, message_event(conversation.id)})

    refute has_element?(lv, ".header-dot-unread")
    assert Repo.get!(Conversation, conversation.id).buyer_last_read_at
  end

  test ":marked_read asks the database again: the dot goes once nothing is unread",
       %{conn: conn, buyer: buyer, artist: artist} do
    # Unread for the buyer: never opened.
    conversation =
      insert_conversation(buyer.id, artist.id, %{last_event_at: ~U[2026-04-10 10:00:00.000000Z]})

    {:ok, lv, _html} = conn |> log_in_user(buyer) |> live(~p"/")
    assert has_element?(lv, ".header-dot-unread")

    # Opened in another tab: marks it read and tells this page.
    Conversations.mark_conversation_read(conversation, :buyer, buyer.id)

    refute has_element?(lv, ".header-dot-unread")
  end

  test ":marked_read keeps the dot while another conversation is still unread",
       %{conn: conn, buyer: buyer, artist: artist} do
    opened =
      insert_conversation(buyer.id, artist.id, %{last_event_at: ~U[2026-04-10 10:00:00.000000Z]})

    insert_conversation(buyer.id, artist_fixture().id, %{
      last_event_at: ~U[2026-04-10 10:00:00.000000Z]
    })

    {:ok, lv, _html} = conn |> log_in_user(buyer) |> live(~p"/")
    Conversations.mark_conversation_read(opened, :buyer, buyer.id)

    assert has_element?(lv, ".header-dot-unread")
  end

  test "a new conversation for a vendor doesn't crash a page or light the dot",
       %{conn: conn, buyer: buyer, artist: artist} do
    vendor_user = Repo.get!(ArtsyNeighbor.Accounts.User, artist.user_id)
    conversation = insert_conversation(buyer.id, artist.id, %{})

    {:ok, lv, _html} = conn |> log_in_user(vendor_user) |> live(~p"/")
    send(lv.pid, {:new_conversation, conversation})

    refute has_element?(lv, ".header-dot-unread")
    assert Process.alive?(lv.pid)
  end
end
