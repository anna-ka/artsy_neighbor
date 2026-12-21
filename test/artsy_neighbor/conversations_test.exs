defmodule ArtsyNeighbor.ConversationsTest do
  use ArtsyNeighbor.DataCase

  alias ArtsyNeighbor.Conversations
  alias ArtsyNeighbor.Conversations.Conversation
  alias ArtsyNeighbor.Conversations.ConversationEvent
  alias ArtsyNeighbor.Repo

  import ArtsyNeighbor.AccountsFixtures
  import ArtsyNeighbor.ArtistsFixtures

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  # Creates a buyer user and an artist (with its own user), then returns both.
  defp setup_buyer_and_artist do
    buyer = user_fixture()
    artist = artist_fixture()
    {buyer, artist}
  end

  # Creates a conversation directly in the DB, bypassing find_or_create, so we
  # can control timestamps precisely in read-state tests.
  defp insert_conversation(buyer_id, artist_id, attrs \\ %{}) do
    %Conversation{}
    |> Conversation.changeset(%{buyer_id: buyer_id, artist_id: artist_id})
    |> Ecto.Changeset.change(attrs)
    |> Repo.insert!()
  end

  # Sets timestamps on the conversation row directly.
  defp set_times(conversation, times) do
    Repo.update_all(from(c in Conversation, where: c.id == ^conversation.id), set: times)
  end

  defp hours_ago(hours) do
    DateTime.utc_now() |> DateTime.add(-hours * 3600)
  end

  # ---------------------------------------------------------------------------
  # find_or_create_conversation/2
  # ---------------------------------------------------------------------------

  describe "find_or_create_conversation/2" do
    # Audit C-12: two requests at the same moment can both find no
    # conversation and both insert. The second insert must give an error
    # on the changeset (find_or_create_conversation/2 then uses the
    # conversation already there), not crash. Two requests at once can't
    # be made in a test, so this tries the second insert directly.
    test "a second conversation for the same buyer and artist is an error, not a crash" do
      {buyer, artist} = setup_buyer_and_artist()
      {:ok, _first} = Conversations.find_or_create_conversation(buyer.id, artist.id)

      assert {:error, changeset} =
               %Conversation{}
               |> Conversation.changeset(%{buyer_id: buyer.id, artist_id: artist.id})
               |> Repo.insert()

      assert changeset.errors[:buyer_id]
    end

    test "creates a new conversation when none exists" do
      {buyer, artist} = setup_buyer_and_artist()

      assert {:ok, %Conversation{} = conv} =
               Conversations.find_or_create_conversation(buyer.id, artist.id)

      assert conv.buyer_id == buyer.id
      assert conv.artist_id == artist.id
    end

    test "returns the existing conversation when called again with the same buyer and artist" do
      {buyer, artist} = setup_buyer_and_artist()

      {:ok, first} = Conversations.find_or_create_conversation(buyer.id, artist.id)
      {:ok, second} = Conversations.find_or_create_conversation(buyer.id, artist.id)

      # Same database row — not a duplicate.
      assert first.id == second.id
      assert Repo.aggregate(Conversation, :count) == 1
    end

    test "broadcasts {:new_conversation, conversation} to artist's user PubSub topic when created" do
      {buyer, artist} = setup_buyer_and_artist()

      # Subscribe on behalf of the artist's user so we can assert the message arrives.
      Phoenix.PubSub.subscribe(ArtsyNeighbor.PubSub, "user:#{artist.user_id}")

      {:ok, conv} = Conversations.find_or_create_conversation(buyer.id, artist.id)

      assert_receive {:new_conversation, ^conv}
    end

    test "does NOT broadcast {:new_conversation} when an existing conversation is returned" do
      {buyer, artist} = setup_buyer_and_artist()

      # First call — creates the conversation (and fires the broadcast).
      {:ok, _} = Conversations.find_or_create_conversation(buyer.id, artist.id)

      # Now subscribe and call again — this time it should be a no-op.
      Phoenix.PubSub.subscribe(ArtsyNeighbor.PubSub, "user:#{artist.user_id}")

      {:ok, _} = Conversations.find_or_create_conversation(buyer.id, artist.id)

      refute_receive {:new_conversation, _}
    end
  end

  # ---------------------------------------------------------------------------
  # create_message_event/4
  # ---------------------------------------------------------------------------

  describe "create_message_event/4" do
    setup do
      {buyer, artist} = setup_buyer_and_artist()
      {:ok, conv} = Conversations.find_or_create_conversation(buyer.id, artist.id)
      # Preload artist so the function can access artist.user_id for broadcasts.
      conv = Repo.preload(conv, :artist)
      %{buyer: buyer, artist: artist, conv: conv}
    end

    test "creates a ConversationEvent with correct fields", %{buyer: buyer, conv: conv} do
      assert {:ok, %ConversationEvent{} = event} =
               Conversations.create_message_event(conv, buyer.id, :buyer, "Hello!")

      assert event.body == "Hello!"
      assert event.actor_type == :buyer
      assert event.actor_id == buyer.id
      assert event.event_type == :message
      assert event.conversation_id == conv.id
    end

    test "stamps last_event_at on the conversation after creation", %{buyer: buyer, conv: conv} do
      assert is_nil(conv.last_event_at)

      {:ok, _event} = Conversations.create_message_event(conv, buyer.id, :buyer, "Hi")

      updated = Repo.get!(Conversation, conv.id)
      refute is_nil(updated.last_event_at)
    end

    test "returns {:error, changeset} when body is blank", %{buyer: buyer, conv: conv} do
      assert {:error, %Ecto.Changeset{} = cs} =
               Conversations.create_message_event(conv, buyer.id, :buyer, "")

      assert "can't be blank" in errors_on(cs).body
    end

    test "broadcasts {:new_message, event} to the conversation topic", %{buyer: buyer, conv: conv} do
      Phoenix.PubSub.subscribe(ArtsyNeighbor.PubSub, "conversation:#{conv.id}")

      {:ok, event} = Conversations.create_message_event(conv, buyer.id, :buyer, "Hey!")

      assert_receive {:new_message, ^event}
    end

    test "when actor_type is :buyer — broadcasts {:conversation_updated} to artist's user topic",
         %{buyer: buyer, artist: artist, conv: conv} do
      # Artist's user inbox should light up.
      Phoenix.PubSub.subscribe(ArtsyNeighbor.PubSub, "user:#{artist.user_id}")
      # Buyer's own inbox should NOT receive this notification.
      Phoenix.PubSub.subscribe(ArtsyNeighbor.PubSub, "user:#{buyer.id}")

      {:ok, event} =
        Conversations.create_message_event(conv, buyer.id, :buyer, "Message from buyer")

      assert_receive {:conversation_updated, ^event}

      # The buyer's own inbox should not be notified — they sent the message.
      refute_receive {:conversation_updated, _}
    end

    test "when actor_type is :vendor — broadcasts {:conversation_updated} to buyer's user topic",
         %{buyer: buyer, artist: artist, conv: conv} do
      vendor_user = artist.user_id

      # Buyer's inbox should light up.
      Phoenix.PubSub.subscribe(ArtsyNeighbor.PubSub, "user:#{buyer.id}")
      # Vendor/artist's inbox should NOT receive this notification.
      Phoenix.PubSub.subscribe(ArtsyNeighbor.PubSub, "user:#{vendor_user}")

      {:ok, event} =
        Conversations.create_message_event(conv, vendor_user, :vendor, "Reply from vendor")

      assert_receive {:conversation_updated, ^event}

      # The vendor's own inbox should not be notified — they sent the message.
      refute_receive {:conversation_updated, _}
    end

    # Audit S-8 (2026-12-02): a removed artist can read but not write.
    test "a vendor whose profile was removed can't send, even with a conversation loaded before",
         %{artist: artist, conv: conv} do
      # conv still has the artist as :active (loaded before the removal).
      {:ok, _} = ArtsyNeighbor.Artists.soft_delete_artist(artist)

      assert Conversations.create_message_event(conv, artist.user_id, :vendor, "Hello") ==
               {:error, :artist_removed}

      assert Repo.all(from(e in ConversationEvent, where: e.conversation_id == ^conv.id)) == []
    end

    test "a vendor whose profile was removed can't delete their messages; the buyer still can",
         %{buyer: buyer, artist: artist, conv: conv} do
      {:ok, vendor_message} =
        Conversations.create_message_event(conv, artist.user_id, :vendor, "Hello")

      {:ok, buyer_message} = Conversations.create_message_event(conv, buyer.id, :buyer, "Hi")
      {:ok, _} = ArtsyNeighbor.Artists.soft_delete_artist(artist)

      assert Conversations.soft_delete_event(vendor_message, artist.user_id) ==
               {:error, :artist_removed}

      assert Repo.get!(ConversationEvent, vendor_message.id).status == :active

      assert {:ok, deleted} = Conversations.soft_delete_event(buyer_message, buyer.id)
      assert deleted.status == :deleted
    end

    test "a vendor who hid their own profile (:inactive) can still send",
         %{artist: artist, conv: conv} do
      {:ok, _} = ArtsyNeighbor.Artists.deactivate_artist(artist)

      assert {:ok, %ConversationEvent{}} =
               Conversations.create_message_event(conv, artist.user_id, :vendor, "Hello")
    end
  end

  # ---------------------------------------------------------------------------
  # create_message_event/4 and unread (audit C-11)
  # ---------------------------------------------------------------------------

  # Sending a message used to mark the conversation unread for the
  # sender too. Times are an hour or two back, so that "now"
  # (to the second) is clearly later.
  describe "create_message_event/4 and unread" do
    setup do
      {buyer, artist} = setup_buyer_and_artist()
      conv = insert_conversation(buyer.id, artist.id) |> Repo.preload(:artist)
      %{buyer: buyer, artist: artist, conv: conv}
    end

    test "a message is unread for the recipient, not for the sender",
         %{buyer: buyer, artist: artist, conv: conv} do
      # Both had read everything.
      set_times(conv,
        last_event_at: hours_ago(2),
        buyer_last_read_at: hours_ago(2),
        vendor_last_read_at: hours_ago(2)
      )

      {:ok, _event} = Conversations.create_message_event(conv, buyer.id, :buyer, "Hi")

      refute conv.id in Conversations.list_unread_conversation_ids_for_buyer(buyer.id)
      assert conv.id in Conversations.list_unread_conversation_ids_for_artist(artist.id)
    end

    test "the vendor's message is unread for the buyer, not for the vendor",
         %{buyer: buyer, artist: artist, conv: conv} do
      set_times(conv,
        last_event_at: hours_ago(2),
        buyer_last_read_at: hours_ago(2),
        vendor_last_read_at: hours_ago(2)
      )

      {:ok, _event} = Conversations.create_message_event(conv, artist.user_id, :vendor, "Hi")

      assert conv.id in Conversations.list_unread_conversation_ids_for_buyer(buyer.id)
      refute conv.id in Conversations.list_unread_conversation_ids_for_artist(artist.id)
    end

    test "the first message of a conversation is not unread for its sender",
         %{buyer: buyer, conv: conv} do
      {:ok, _event} = Conversations.create_message_event(conv, buyer.id, :buyer, "Hi")

      refute conv.id in Conversations.list_unread_conversation_ids_for_buyer(buyer.id)
    end

    test "a message the sender hadn't seen yet stays unread for them",
         %{buyer: buyer, conv: conv} do
      # The vendor wrote an hour ago; the buyer last looked two hours ago.
      set_times(conv, last_event_at: hours_ago(1), buyer_last_read_at: hours_ago(2))

      {:ok, _event} = Conversations.create_message_event(conv, buyer.id, :buyer, "Hi")

      assert conv.id in Conversations.list_unread_conversation_ids_for_buyer(buyer.id)
    end

    test "a buyer who never opened the conversation keeps it unread",
         %{buyer: buyer, conv: conv} do
      # Something happened, and buyer_last_read_at is nil.
      set_times(conv, last_event_at: hours_ago(1))

      {:ok, _event} = Conversations.create_message_event(conv, buyer.id, :buyer, "Hi")

      assert conv.id in Conversations.list_unread_conversation_ids_for_buyer(buyer.id)
    end

    test "a platform message is unread for its owner" do
      user = user_fixture()
      {:ok, inbox} = Conversations.get_or_create_system_conversation(user.id)
      set_times(inbox, last_event_at: hours_ago(2), buyer_last_read_at: hours_ago(2))

      {:ok, _event} = Conversations.post_system_message(inbox, "Welcome")

      assert inbox.id in Conversations.list_unread_system_conversation_ids_for_user(user.id)
    end
  end

  # ---------------------------------------------------------------------------
  # list_events_page/3
  # ---------------------------------------------------------------------------

  describe "list_events_page/3" do
    setup do
      {buyer, artist} = setup_buyer_and_artist()
      {:ok, conv} = Conversations.find_or_create_conversation(buyer.id, artist.id)
      %{buyer: buyer, conv: conv}
    end

    # Inserts a message with the given time, so tests can put several
    # in the same second, as happens on the site.
    defp insert_event_at(conv, buyer, body, inserted_at) do
      Repo.insert!(%ConversationEvent{
        conversation_id: conv.id,
        actor_type: :buyer,
        actor_id: buyer.id,
        event_type: :message,
        body: body,
        inserted_at: inserted_at
      })
    end

    defp bodies(events) do
      Enum.map(events, fn event -> event.body end)
    end

    test "the newest page has the newest events, oldest first, and says if there are earlier ones",
         %{buyer: buyer, conv: conv} do
      start = ~U[2026-12-01 10:00:00Z]

      for minute <- 1..5 do
        insert_event_at(conv, buyer, "m#{minute}", DateTime.add(start, minute, :minute))
      end

      {events, more_earlier} = Conversations.list_events_page(conv.id, nil, 3)
      assert bodies(events) == ["m3", "m4", "m5"]
      assert more_earlier

      {earlier, more_earlier} = Conversations.list_events_page(conv.id, hd(events), 3)
      assert bodies(earlier) == ["m1", "m2"]
      refute more_earlier
    end

    test "exactly a page's worth of events: no earlier ones", %{buyer: buyer, conv: conv} do
      start = ~U[2026-12-01 10:00:00Z]

      for minute <- 1..3 do
        insert_event_at(conv, buyer, "m#{minute}", DateTime.add(start, minute, :minute))
      end

      {events, more_earlier} = Conversations.list_events_page(conv.id, nil, 3)
      assert bodies(events) == ["m1", "m2", "m3"]
      refute more_earlier
    end

    # Audit C-9: inserted_at has whole seconds only, so paging by it
    # alone would skip the events that share a second with the earliest
    # one shown.
    test "events in the same second are neither skipped nor repeated", %{
      buyer: buyer,
      conv: conv
    } do
      same_second = ~U[2026-12-01 10:00:00Z]

      for n <- 1..5 do
        insert_event_at(conv, buyer, "m#{n}", same_second)
      end

      {page1, more1} = Conversations.list_events_page(conv.id, nil, 2)
      {page2, more2} = Conversations.list_events_page(conv.id, hd(page1), 2)
      {page3, more3} = Conversations.list_events_page(conv.id, hd(page2), 2)

      assert bodies(page1) == ["m4", "m5"]
      assert more1
      assert bodies(page2) == ["m2", "m3"]
      assert more2
      assert bodies(page3) == ["m1"]
      refute more3
    end

    test "only the conversation's own events", %{buyer: buyer, conv: conv} do
      other_artist = artist_fixture()
      {:ok, other_conv} = Conversations.find_or_create_conversation(buyer.id, other_artist.id)

      insert_event_at(conv, buyer, "mine", ~U[2026-12-01 10:00:00Z])
      insert_event_at(other_conv, buyer, "other", ~U[2026-12-01 10:00:00Z])

      assert {[%ConversationEvent{body: "mine"}], false} =
               Conversations.list_events_page(conv.id)
    end
  end

  # ---------------------------------------------------------------------------
  # mark_conversation_read/3
  # ---------------------------------------------------------------------------

  describe "mark_conversation_read/3" do
    setup do
      {buyer, artist} = setup_buyer_and_artist()

      conv =
        insert_conversation(buyer.id, artist.id, %{last_event_at: ~U[2026-04-10 12:00:00.000000Z]})

      %{buyer: buyer, artist: artist, conv: conv}
    end

    test "when role is :buyer — sets buyer_last_read_at, does not touch vendor_last_read_at",
         %{buyer: buyer, conv: conv} do
      assert is_nil(conv.buyer_last_read_at)
      assert is_nil(conv.vendor_last_read_at)

      Conversations.mark_conversation_read(conv, :buyer, buyer.id)

      updated = Repo.get!(Conversation, conv.id)
      refute is_nil(updated.buyer_last_read_at)
      assert is_nil(updated.vendor_last_read_at)
    end

    test "when role is :vendor — sets vendor_last_read_at, does not touch buyer_last_read_at",
         %{artist: artist, conv: conv} do
      vendor_user_id = artist.user_id
      assert is_nil(conv.vendor_last_read_at)
      assert is_nil(conv.buyer_last_read_at)

      Conversations.mark_conversation_read(conv, :vendor, vendor_user_id)

      updated = Repo.get!(Conversation, conv.id)
      refute is_nil(updated.vendor_last_read_at)
      assert is_nil(updated.buyer_last_read_at)
    end

    test "broadcasts {:marked_read, conversation_id} to the given user's PubSub topic",
         %{buyer: buyer, conv: conv} do
      Phoenix.PubSub.subscribe(ArtsyNeighbor.PubSub, "user:#{buyer.id}")

      Conversations.mark_conversation_read(conv, :buyer, buyer.id)

      assert_receive {:marked_read, conv_id}
      assert conv_id == conv.id
    end
  end

  # ---------------------------------------------------------------------------
  # has_unread_conversations?/2
  # ---------------------------------------------------------------------------

  describe "has_unread_conversations?/2" do
    test "returns false when user has no conversations" do
      user = user_fixture()
      refute Conversations.has_unread_conversations?(user.id, nil)
    end

    test "returns false when all buyer conversations are read (last_event_at <= buyer_last_read_at)" do
      {buyer, artist} = setup_buyer_and_artist()
      # last_event_at is older than buyer_last_read_at — already read.
      insert_conversation(buyer.id, artist.id, %{
        last_event_at: ~U[2026-04-10 10:00:00.000000Z],
        buyer_last_read_at: ~U[2026-04-10 11:00:00.000000Z]
      })

      refute Conversations.has_unread_conversations?(buyer.id, nil)
    end

    test "returns true when buyer has an unread conversation (last_event_at > buyer_last_read_at)" do
      {buyer, artist} = setup_buyer_and_artist()

      insert_conversation(buyer.id, artist.id, %{
        last_event_at: ~U[2026-04-10 12:00:00.000000Z],
        buyer_last_read_at: ~U[2026-04-10 11:00:00.000000Z]
      })

      assert Conversations.has_unread_conversations?(buyer.id, nil)
    end

    test "returns true when buyer_last_read_at is nil (conversation never opened)" do
      {buyer, artist} = setup_buyer_and_artist()

      insert_conversation(buyer.id, artist.id, %{
        last_event_at: ~U[2026-04-10 12:00:00.000000Z]
        # buyer_last_read_at left as nil
      })

      assert Conversations.has_unread_conversations?(buyer.id, nil)
    end

    test "returns true when vendor has an unread conversation (last_event_at > vendor_last_read_at)" do
      {buyer, artist} = setup_buyer_and_artist()

      insert_conversation(buyer.id, artist.id, %{
        last_event_at: ~U[2026-04-10 12:00:00.000000Z],
        vendor_last_read_at: ~U[2026-04-10 11:00:00.000000Z]
      })

      # artist_id must be provided for vendor-side unread check.
      assert Conversations.has_unread_conversations?(artist.user_id, artist.id)
    end

    test "returns false when artist_id is nil even if vendor_last_read_at would indicate unread" do
      {buyer, artist} = setup_buyer_and_artist()

      insert_conversation(buyer.id, artist.id, %{
        last_event_at: ~U[2026-04-10 12:00:00.000000Z],
        vendor_last_read_at: ~U[2026-04-10 11:00:00.000000Z],
        # buyer side is already read
        buyer_last_read_at: ~U[2026-04-10 13:00:00.000000Z]
      })

      # No artist_id passed — buyer side is read, vendor side is skipped.
      refute Conversations.has_unread_conversations?(buyer.id, nil)
    end

    test "returns false when last_event_at is nil (no messages yet)" do
      {buyer, artist} = setup_buyer_and_artist()
      # Conversation exists but has never had any events.
      insert_conversation(buyer.id, artist.id, %{})

      refute Conversations.has_unread_conversations?(buyer.id, nil)
    end
  end

  # ---------------------------------------------------------------------------
  # list_unread_conversation_ids/2 and list_unread_conversation_ids_for_buyer/1
  # ---------------------------------------------------------------------------

  describe "list_unread_conversation_ids/2" do
    test "returns the user's unread conversations in every role, and no read or archived ones" do
      {buyer, artist} = setup_buyer_and_artist()
      # The artist's own user is a buyer elsewhere too.
      vendor_user_id = artist.user_id
      other_artist = artist_fixture()

      as_vendor =
        insert_conversation(buyer.id, artist.id, %{last_event_at: ~U[2026-04-10 12:00:00.000000Z]})

      as_buyer =
        insert_conversation(vendor_user_id, other_artist.id, %{
          last_event_at: ~U[2026-04-10 12:00:00.000000Z]
        })

      {:ok, platform_inbox} = Conversations.get_or_create_system_conversation(vendor_user_id)

      platform_inbox =
        platform_inbox
        |> Ecto.Changeset.change(last_event_at: ~U[2026-04-10 12:00:00.000000Z])
        |> Repo.update!()

      # Read as vendor: not listed.
      read =
        insert_conversation(user_fixture().id, artist.id, %{
          last_event_at: ~U[2026-04-10 10:00:00.000000Z],
          vendor_last_read_at: ~U[2026-04-10 11:00:00.000000Z]
        })

      # Unread but archived: not listed.
      archived =
        insert_conversation(user_fixture().id, artist.id, %{
          last_event_at: ~U[2026-04-10 12:00:00.000000Z],
          status: :archived
        })

      ids = Conversations.list_unread_conversation_ids(vendor_user_id, artist.id)

      assert Enum.sort(ids) == Enum.sort([as_vendor.id, as_buyer.id, platform_inbox.id])
      refute read.id in ids
      refute archived.id in ids
      # Without the artist profile, only the buyer and platform-inbox ones.
      assert Enum.sort(Conversations.list_unread_conversation_ids(vendor_user_id, nil)) ==
               Enum.sort([as_buyer.id, platform_inbox.id])
    end
  end

  describe "list_unread_conversation_ids_for_buyer/1" do
    test "returns IDs of conversations with unread messages for the buyer" do
      {buyer, artist} = setup_buyer_and_artist()

      unread =
        insert_conversation(buyer.id, artist.id, %{
          last_event_at: ~U[2026-04-10 12:00:00.000000Z]
          # buyer_last_read_at nil — never opened
        })

      ids = Conversations.list_unread_conversation_ids_for_buyer(buyer.id)
      assert unread.id in ids
    end

    test "does not return IDs of read conversations" do
      {buyer, artist} = setup_buyer_and_artist()

      read =
        insert_conversation(buyer.id, artist.id, %{
          last_event_at: ~U[2026-04-10 10:00:00.000000Z],
          buyer_last_read_at: ~U[2026-04-10 11:00:00.000000Z]
        })

      ids = Conversations.list_unread_conversation_ids_for_buyer(buyer.id)
      refute read.id in ids
    end

    test "does not return IDs of conversations with no messages (null last_event_at)" do
      {buyer, artist} = setup_buyer_and_artist()
      no_messages = insert_conversation(buyer.id, artist.id, %{})

      ids = Conversations.list_unread_conversation_ids_for_buyer(buyer.id)
      refute no_messages.id in ids
    end

    test "returns only the buyer's own unread conversations, not another user's" do
      {buyer, artist} = setup_buyer_and_artist()
      other_buyer = user_fixture()

      _mine =
        insert_conversation(buyer.id, artist.id, %{
          last_event_at: ~U[2026-04-10 12:00:00.000000Z]
        })

      _theirs =
        insert_conversation(other_buyer.id, artist.id, %{
          last_event_at: ~U[2026-04-10 12:00:00.000000Z]
        })

      ids = Conversations.list_unread_conversation_ids_for_buyer(buyer.id)
      # Should contain only the buyer's conversation.
      assert length(ids) == 1
    end
  end

  # ---------------------------------------------------------------------------
  # list_unread_conversation_ids_for_artist/1
  # ---------------------------------------------------------------------------

  describe "list_unread_conversation_ids_for_artist/1" do
    test "returns IDs of conversations with unread messages for the artist" do
      {buyer, artist} = setup_buyer_and_artist()

      unread =
        insert_conversation(buyer.id, artist.id, %{
          last_event_at: ~U[2026-04-10 12:00:00.000000Z]
          # vendor_last_read_at nil — never opened
        })

      ids = Conversations.list_unread_conversation_ids_for_artist(artist.id)
      assert unread.id in ids
    end

    test "does not return IDs of read conversations" do
      {buyer, artist} = setup_buyer_and_artist()

      read =
        insert_conversation(buyer.id, artist.id, %{
          last_event_at: ~U[2026-04-10 10:00:00.000000Z],
          vendor_last_read_at: ~U[2026-04-10 11:00:00.000000Z]
        })

      ids = Conversations.list_unread_conversation_ids_for_artist(artist.id)
      refute read.id in ids
    end

    test "does not return IDs of conversations with no messages (null last_event_at)" do
      {buyer, artist} = setup_buyer_and_artist()
      no_messages = insert_conversation(buyer.id, artist.id, %{})

      ids = Conversations.list_unread_conversation_ids_for_artist(artist.id)
      refute no_messages.id in ids
    end

    test "does not return conversations belonging to a different artist" do
      {buyer, artist} = setup_buyer_and_artist()
      other_artist = artist_fixture()

      _mine =
        insert_conversation(buyer.id, artist.id, %{
          last_event_at: ~U[2026-04-10 12:00:00.000000Z]
        })

      _theirs =
        insert_conversation(buyer.id, other_artist.id, %{
          last_event_at: ~U[2026-04-10 12:00:00.000000Z]
        })

      ids = Conversations.list_unread_conversation_ids_for_artist(artist.id)
      assert length(ids) == 1
    end
  end

  # ---------------------------------------------------------------------------
  # soft_delete_conversation/1, restore_conversation/1
  # ---------------------------------------------------------------------------

  describe "soft_delete_conversation/1" do
    test "sets status to :archived and stamps status_changed_at" do
      {buyer, artist} = setup_buyer_and_artist()
      conv = insert_conversation(buyer.id, artist.id)
      assert is_nil(conv.status_changed_at)

      assert {:ok, updated} = Conversations.soft_delete_conversation(conv)

      assert updated.status == :archived
      refute is_nil(updated.status_changed_at)
    end
  end

  describe "restore_conversation/1" do
    test "sets status back to :active" do
      {buyer, artist} = setup_buyer_and_artist()
      conv = insert_conversation(buyer.id, artist.id, %{status: :archived})

      assert {:ok, updated} = Conversations.restore_conversation(conv)
      assert updated.status == :active
    end

    test "refuses with {:error, :already_active} when the conversation is already :active" do
      {buyer, artist} = setup_buyer_and_artist()
      conv = insert_conversation(buyer.id, artist.id)

      assert {:error, :already_active} = Conversations.restore_conversation(conv)
    end
  end

  # ---------------------------------------------------------------------------
  # Status scoping — archived conversations are hidden from every
  # participant-facing read path.
  # ---------------------------------------------------------------------------

  describe "status scoping for archived conversations" do
    test "get_conversation/1 returns nil for an archived conversation" do
      {buyer, artist} = setup_buyer_and_artist()
      conv = insert_conversation(buyer.id, artist.id, %{status: :archived})

      assert is_nil(Conversations.get_conversation(conv.id))
    end

    test "get_conversation/1 returns the conversation when :active" do
      {buyer, artist} = setup_buyer_and_artist()
      conv = insert_conversation(buyer.id, artist.id)

      assert %Conversation{} = Conversations.get_conversation(conv.id)
    end

    test "list_conversations_for_buyer/1 excludes archived conversations" do
      {buyer, artist} = setup_buyer_and_artist()
      archived = insert_conversation(buyer.id, artist.id, %{status: :archived})

      ids = Enum.map(Conversations.list_conversations_for_buyer(buyer.id), fn c -> c.id end)
      refute archived.id in ids
    end

    test "list_conversations_for_artist/1 excludes archived conversations" do
      {buyer, artist} = setup_buyer_and_artist()
      archived = insert_conversation(buyer.id, artist.id, %{status: :archived})

      ids = Enum.map(Conversations.list_conversations_for_artist(artist.id), fn c -> c.id end)
      refute archived.id in ids
    end

    test "list_conversations_for_user/1 excludes archived conversations" do
      {buyer, artist} = setup_buyer_and_artist()
      archived = insert_conversation(buyer.id, artist.id, %{status: :archived})

      ids = Enum.map(Conversations.list_conversations_for_user(buyer.id), fn c -> c.id end)
      refute archived.id in ids
    end

    test "list_unread_conversation_ids_for_buyer/1 excludes an archived-but-unread conversation" do
      {buyer, artist} = setup_buyer_and_artist()

      archived =
        insert_conversation(buyer.id, artist.id, %{
          status: :archived,
          last_event_at: ~U[2026-04-10 12:00:00.000000Z]
        })

      refute archived.id in Conversations.list_unread_conversation_ids_for_buyer(buyer.id)
    end

    test "list_unread_conversation_ids_for_artist/1 excludes an archived-but-unread conversation" do
      {buyer, artist} = setup_buyer_and_artist()

      archived =
        insert_conversation(buyer.id, artist.id, %{
          status: :archived,
          last_event_at: ~U[2026-04-10 12:00:00.000000Z]
        })

      refute archived.id in Conversations.list_unread_conversation_ids_for_artist(artist.id)
    end

    test "has_unread_conversations?/2 ignores an archived-but-unread conversation" do
      {buyer, artist} = setup_buyer_and_artist()

      insert_conversation(buyer.id, artist.id, %{
        status: :archived,
        last_event_at: ~U[2026-04-10 12:00:00.000000Z]
      })

      refute Conversations.has_unread_conversations?(buyer.id, nil)
    end

    test "list_system_conversations_for_user/1 excludes an archived system conversation" do
      user = user_fixture()
      {:ok, system_conv} = Conversations.get_or_create_system_conversation(user.id)
      {:ok, _archived} = Conversations.soft_delete_conversation(system_conv)

      assert Conversations.list_system_conversations_for_user(user.id) == []
    end

    test "list_unread_system_conversation_ids_for_user/1 excludes an archived system conversation" do
      user = user_fixture()
      {:ok, system_conv} = Conversations.get_or_create_system_conversation(user.id)
      {:ok, _event} = Conversations.post_system_message(system_conv, "Welcome!")
      system_conv = Repo.get!(Conversation, system_conv.id)
      {:ok, _archived} = Conversations.soft_delete_conversation(system_conv)

      assert Conversations.list_unread_system_conversation_ids_for_user(user.id) == []
    end
  end

  # ---------------------------------------------------------------------------
  # get_conv_event/1, soft_delete_event/2
  # ---------------------------------------------------------------------------

  describe "get_conv_event/1" do
    test "returns the event when it exists" do
      {buyer, artist} = setup_buyer_and_artist()
      {:ok, conv} = Conversations.find_or_create_conversation(buyer.id, artist.id)
      conv = Repo.preload(conv, :artist)
      {:ok, event} = Conversations.create_message_event(conv, buyer.id, :buyer, "Hi")

      assert %ConversationEvent{id: id} = Conversations.get_conv_event(event.id)
      assert id == event.id
    end

    test "returns nil when the event doesn't exist" do
      assert is_nil(Conversations.get_conv_event(999_999))
    end
  end

  describe "soft_delete_event/2" do
    setup do
      {buyer, artist} = setup_buyer_and_artist()
      {:ok, conv} = Conversations.find_or_create_conversation(buyer.id, artist.id)
      conv = Repo.preload(conv, :artist)
      {:ok, event} = Conversations.create_message_event(conv, buyer.id, :buyer, "Delete me")
      %{buyer: buyer, artist: artist, conv: conv, event: event}
    end

    test "the sender can delete their own message — status becomes :deleted", %{
      buyer: buyer,
      event: event
    } do
      assert {:ok, updated} = Conversations.soft_delete_event(event, buyer.id)
      assert updated.status == :deleted
    end

    test "a different user cannot delete someone else's message", %{artist: artist, event: event} do
      assert {:error, :not_owner} = Conversations.soft_delete_event(event, artist.user_id)

      # Confirm nothing changed in the DB.
      assert Repo.get!(ConversationEvent, event.id).status == :active
    end

    test "a :status_change event can never be deleted, even by its own actor", %{
      buyer: buyer,
      conv: conv
    } do
      {:ok, status_event} =
        %ConversationEvent{event_type: :status_change}
        |> ConversationEvent.status_change_changeset(%{
          actor_type: :buyer,
          actor_id: buyer.id,
          to_status: "confirmed",
          conversation_id: conv.id
        })
        |> Repo.insert()

      assert {:error, :not_a_message} = Conversations.soft_delete_event(status_event, buyer.id)
    end
  end

  # ---------------------------------------------------------------------------
  # hard_delete_conversation_dev/2
  # ---------------------------------------------------------------------------

  describe "hard_delete_conversation_dev/2" do
    # A conversation with one message from the buyer; returns it.
    defp conversation_with_message(buyer, artist) do
      {:ok, conv} = Conversations.find_or_create_conversation(buyer.id, artist.id)
      conv = Repo.preload(conv, :artist)
      {:ok, _event} = Conversations.create_message_event(conv, buyer.id, :buyer, "Bye")
      conv
    end

    defp event_count(conv) do
      Repo.aggregate(from(e in ConversationEvent, where: e.conversation_id == ^conv.id), :count)
    end

    test "the conversation's artist deletes it and all its events" do
      {buyer, artist} = setup_buyer_and_artist()
      conv = conversation_with_message(buyer, artist)

      assert {:ok, _} =
               Conversations.hard_delete_conversation_dev(artist_scope_fixture(artist), conv.id)

      assert is_nil(Repo.get(Conversation, conv.id))
      assert event_count(conv) == 0
    end

    test "another artist gets :not_found and nothing is deleted" do
      {buyer, artist} = setup_buyer_and_artist()
      conv = conversation_with_message(buyer, artist)
      other_scope = artist_scope_fixture(artist_fixture())

      assert {:error, :not_found} =
               Conversations.hard_delete_conversation_dev(other_scope, conv.id)

      assert Repo.get(Conversation, conv.id)
      assert event_count(conv) == 1
    end

    test "the buyer, or anyone without an artist profile, gets :not_found" do
      {buyer, artist} = setup_buyer_and_artist()
      conv = conversation_with_message(buyer, artist)

      assert {:error, :not_found} =
               Conversations.hard_delete_conversation_dev(user_scope_fixture(buyer), conv.id)

      assert {:error, :not_found} = Conversations.hard_delete_conversation_dev(nil, conv.id)
      assert Repo.get(Conversation, conv.id)
    end

    test "a conversation that is already gone, or a missing id, gives :not_found" do
      {buyer, artist} = setup_buyer_and_artist()
      conv = conversation_with_message(buyer, artist)
      scope = artist_scope_fixture(artist)

      assert {:ok, _} = Conversations.hard_delete_conversation_dev(scope, conv.id)
      assert {:error, :not_found} = Conversations.hard_delete_conversation_dev(scope, conv.id)
      assert {:error, :not_found} = Conversations.hard_delete_conversation_dev(scope, nil)
    end

    # Before, the messages were deleted first and then the database
    # refused the conversation (orders.conversation_id has no cascade),
    # with an exception: the messages were lost and the page crashed.
    test "a conversation with an order is refused, and its messages are kept" do
      {buyer, artist} = setup_buyer_and_artist()
      conv = conversation_with_message(buyer, artist)

      _order =
        ArtsyNeighbor.OrdersFixtures.order_fixture(%{buyer_id: buyer.id, artist_id: artist.id})

      assert {:error, :has_orders} =
               Conversations.hard_delete_conversation_dev(artist_scope_fixture(artist), conv.id)

      assert Repo.get(Conversation, conv.id)
      assert event_count(conv) == 1
    end
  end
end
