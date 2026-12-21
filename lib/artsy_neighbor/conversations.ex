defmodule ArtsyNeighbor.Conversations do
  @moduledoc """
  The Conversations context.
  """

  # How many events (messages and order events) a conversation page
  # shows when it opens, and how many more each press of "Show earlier
  # messages" adds (list_events_page/3).
  @conversation_events_limit 50

  import Ecto.Query, warn: false
  alias ArtsyNeighbor.Repo

  alias ArtsyNeighbor.Artists
  alias ArtsyNeighbor.Conversations.Conversation
  alias ArtsyNeighbor.Conversations.ConversationEvent
  alias ArtsyNeighbor.RateLimit

  @doc """
  Subscribes to scoped notifications about any conversation changes.

  The broadcasted messages match the pattern:

    * {:created, %Conversation{}}
    * {:updated, %Conversation{}}
    * {:deleted, %Conversation{}}

  """
  def subscribe_to_conversation(conversation_id) do
    Phoenix.PubSub.subscribe(ArtsyNeighbor.PubSub, "conversation:#{conversation_id}")
  end

  defp broadcast_to_conversation(conversation_id, message) do
    Phoenix.PubSub.broadcast(ArtsyNeighbor.PubSub, "conversation:#{conversation_id}", message)
  end

  @doc """
  Broadcasts an order status-change event to the conversation thread and to the
  other party's inbox (for the unread dot). Called by the Orders context after
  each state transition so the live chat updates in real time.
  Only used for :order conversations — system conversations use post_system_message/2.
  """
  def broadcast_order_event(conversation_id, %ConversationEvent{} = event) do
    broadcast_to_conversation(conversation_id, {:new_message, event})

    conversation = Repo.get!(Conversation, conversation_id) |> Repo.preload(artist: [])

    case event.actor_type do
      :buyer ->
        broadcast_to_user(conversation.artist.user_id, {:conversation_updated, event})

      :vendor ->
        broadcast_to_user(conversation.buyer_id, {:conversation_updated, event})

      # A change by the platform (an admin): neither of them made it, so
      # both get told.
      :system ->
        broadcast_to_user(conversation.buyer_id, {:conversation_updated, event})
        broadcast_to_user(conversation.artist.user_id, {:conversation_updated, event})
    end
  end

  # Subscribe to inbox updates for a user
  def subscribe_to_user_conversations(user_id) do
    Phoenix.PubSub.subscribe(ArtsyNeighbor.PubSub, "user:#{user_id}")
  end

  # Private broadcast helper
  defp broadcast_to_user(user_id, message) do
    Phoenix.PubSub.broadcast(ArtsyNeighbor.PubSub, "user:#{user_id}", message)
  end

  @doc """
  Returns a changeset for a conversation.\"""
  def change_conversation(%Conversation{} = conversation, attrs \\ %{}) do
    Conversation.changeset(conversation, attrs)
  end

  @doc \"""  Returns a changeset for a conversation event.
  """
  def change_conversation_event(%ConversationEvent{} = conversation_event, attrs \\ %{}) do
    ConversationEvent.message_changeset(conversation_event, attrs)
  end

  # functions written by Anna

  @doc """
  True if the buyer has ever sent this artist a message, in any of
  their conversations. Messages the buyer has since deleted count too,
  and so do archived conversations: deleting a message mustn't make
  its sender impossible to report (see Reviews.may_report_buyer?/2).
  A message is the buyer's by its `actor_type`: in a conversation
  between one buyer and one artist that is unambiguous, and it doesn't
  depend on `actor_id` being filled in.
  """
  def buyer_has_messaged_artist?(buyer_id, artist_id) do
    from(e in ConversationEvent,
      join: c in Conversation,
      on: c.id == e.conversation_id,
      where:
        c.buyer_id == ^buyer_id and c.artist_id == ^artist_id and
          e.event_type == :message and e.actor_type == :buyer
    )
    |> Repo.exists?()
  end

  @doc """
  Finds an existing conversation between a buyer and artist, or creates
  one if it doesn't exist.

  Two requests at the same moment (a double click, two tabs) can both
  find none; the database lets only one insert through, and the other
  then uses the conversation just made instead of failing (audit C-12).
  """
  def find_or_create_conversation(buyer_id, artist_id) do
    case Repo.get_by(Conversation, buyer_id: buyer_id, artist_id: artist_id) do
      nil ->
        case %Conversation{}
             |> Conversation.changeset(%{buyer_id: buyer_id, artist_id: artist_id})
             |> Repo.insert() do
          {:ok, conversation} ->
            artist = Repo.get!(ArtsyNeighbor.Artists.Artist, conversation.artist_id)
            broadcast_to_user(artist.user_id, {:new_conversation, conversation})
            {:ok, conversation}

          {:error, changeset} ->
            made_meanwhile_or_error(changeset, buyer_id, artist_id)
        end

      conversation ->
        {:ok, conversation}
    end
  end

  # The insert failed. If it was because the same conversation was made
  # at that moment by another request, use that one.
  defp made_meanwhile_or_error(changeset, buyer_id, artist_id) do
    case Repo.get_by(Conversation, buyer_id: buyer_id, artist_id: artist_id) do
      %Conversation{} = conversation -> {:ok, conversation}
      nil -> {:error, changeset}
    end
  end

  @doc """
  For the pages where a buyer opens a conversation with an artist
  (artist page, work page): finds their conversation, or starts one.
  Starting one counts towards the buyer's limit of new conversations
  (`ArtsyNeighbor.RateLimit`, `:new_conversation`); opening one that
  exists doesn't.

  It counts before making the conversation, so several started at the
  same moment (from several pages) can't all slip past the limit. (Two
  clicks at the very same moment for the same artist both count, for
  one conversation: rare, and harmless.)

  Returns `{:ok, conversation}`, `{:error, {:rate_limited, ms_left}}`
  or `{:error, changeset}`. (Tests and sample data use
  `find_or_create_conversation/2`, which has no limit.)
  """
  def open_conversation_with_artist(buyer_id, artist_id) do
    case Repo.get_by(Conversation, buyer_id: buyer_id, artist_id: artist_id) do
      %Conversation{} = conversation ->
        {:ok, conversation}

      nil ->
        case RateLimit.check(:new_conversation, user: buyer_id) do
          :ok -> find_or_create_conversation(buyer_id, artist_id)
          {:error, {:rate_limited, _ms_left}} = refused -> refused
        end
    end
  end

  @doc """
  Filters a Conversation query by the given status. If status is nil, returns
  the query unfiltered.
  """
  def with_status(query, nil), do: query
  def with_status(query, status), do: where(query, [c], c.status == ^status)

  @doc """
    Lists all conversations for a given buyer. Scoped to status: :active —
    an archived (admin-muted) thread shouldn't surface in the buyer's inbox.
  """
  def list_conversations_for_buyer(user_id) do
    Conversation
    |> where([c], c.buyer_id == ^user_id)
    |> with_status(:active)
    # Most recently active conversations first; nil last_event_at (no messages yet) sinks to bottom.
    |> order_by([c], desc_nulls_last: c.last_event_at)
    # The artist's user, for Artists.warning_for_buyers/1.
    |> preload(artist: [:artist_images, :user])
    |> Repo.all()
  end

  @doc """
    Lists all conversations for a given artist. Scoped to status: :active —
    an archived (admin-muted) thread shouldn't surface in the vendor's inbox.
  """
  def list_conversations_for_artist(artist_id) do
    Conversation
    |> where([c], c.artist_id == ^artist_id)
    |> with_status(:active)
    # Most recently active conversations first; nil last_event_at sinks to bottom.
    |> order_by([c], desc_nulls_last: c.last_event_at)
    |> preload([:buyer])
    |> Repo.all()
  end

  @doc """
    Lists all conversations for a given user, whether they are the buyer or artist.
    Scoped to status: :active, same as list_conversations_for_buyer/1 and
    list_conversations_for_artist/1.
  """
  def list_conversations_for_user(user_id) do
    Conversation
    |> where([c], c.buyer_id == ^user_id or c.artist_id == ^user_id)
    |> with_status(:active)
    |> preload([:buyer, artist: :artist_images])
    |> Repo.all()
  end

  @doc """
    Gets a conversation by its ID, unscoped by status — returns an
    :archived one too. Raises if not found. Named to mirror
    list_categories_all_status/0 and friends: the plain get_conversation/1
    below is the scoped/default one, this is the explicit exception.
  """
  def get_conversation_all_status!(id) do
    Repo.get!(Conversation, id)
  end

  @doc """
  Gets a conversation by its ID, scoped to public/participant visibility
  (status: :active). Returns nil if the conversation doesn't exist OR isn't
  currently active, so a direct hit on an archived conversation's URL 404s
  the same way a bad id does, instead of leaking a thread an admin muted.
  For the unscoped admin equivalent, see get_conversation_all_status!/1.
  """
  def get_conversation(id) do
    Conversation
    |> with_status(:active)
    |> Repo.get(id)
  end

  @doc """
  Gets a conversation by its ID with buyer and artist (+ artist images) preloaded.
  Returns nil if not found.
  """
  def get_conversation_with_participants(id) do
    case Repo.get(Conversation, id) do
      nil -> nil
      # The artist's user, for Artists.warning_for_buyers/1.
      conversation -> Repo.preload(conversation, [:buyer, artist: [:artist_images, :user]])
    end
  end

  @doc """
  Lists the newest events of a conversation (at most `limit`), oldest
  first. Used by tests; the conversation page uses `list_events_page/3`,
  which also says whether there are earlier ones.
  """
  def list_events_for_conversation(conversation_id, limit \\ @conversation_events_limit) do
    {events, _more_earlier} = list_events_page(conversation_id, nil, limit)
    events
  end

  @doc """
  Lists one page of a conversation's events (messages and order
  events), at most `limit` of them, oldest first, for the conversation
  page. Returns `{events, more_earlier}`, where `more_earlier` is true
  when there are still earlier events than these.

  `before` is `nil` for the newest page. For the page before that, it is
  the earliest event already shown: the page then has the events just
  before it.

  Events are ordered by `inserted_at` and then `id`, both here and on
  the page. `inserted_at` counts whole seconds only, and two events often
  share a second (an order event and the message right after it), so
  "before" compares both: an earlier second, or the same second and a
  smaller id. Comparing `inserted_at` alone would skip the events that
  share a second with the earliest one shown.
  """
  def list_events_page(conversation_id, before \\ nil, limit \\ @conversation_events_limit) do
    # One more than asked for: if it comes back, there are earlier
    # events, without a second query to ask.
    query =
      from e in ConversationEvent,
        where: e.conversation_id == ^conversation_id,
        order_by: [desc: e.inserted_at, desc: e.id],
        limit: ^(limit + 1)

    newest_first = query |> only_before(before) |> Repo.all()

    more_earlier = length(newest_first) > limit
    events = newest_first |> Enum.take(limit) |> Enum.reverse()

    {events, more_earlier}
  end

  defp only_before(query, nil), do: query

  defp only_before(query, %ConversationEvent{inserted_at: inserted_at, id: id}) do
    from e in query,
      where: e.inserted_at < ^inserted_at or (e.inserted_at == ^inserted_at and e.id < ^id)
  end

  @doc """
    Creates a new conversation event with the given attributes.
  """
  def create_conversation_event(attrs) do
    %ConversationEvent{}
    |> ConversationEvent.message_changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Saves a message from `actor_type` (:buyer, :vendor or :system) in the
  conversation and tells the conversation page and the other side's inbox.

  A vendor whose artist profile has been removed from the site
  (Artists.soft_delete_artist/1) can still read their conversations but
  not write: {:error, :artist_removed}. The profile's status is read from
  the database, under a shared lock held until the message is saved
  (Artists.removed_with_share_lock?/1), not from the conversation passed
  in, which a page may have loaded before the removal. So a message
  can't be saved just after a removal. (A profile the artist hid
  themselves, :inactive, can still write to buyers.)
  """
  def create_message_event(conversation, actor_id, :vendor, body) do
    saved =
      Repo.transact(fn ->
        if Artists.removed_with_share_lock?(conversation.artist_id) do
          {:error, :artist_removed}
        else
          save_message_event(conversation, actor_id, :vendor, body)
        end
      end)

    announce_saved_message(saved, conversation, :vendor)
  end

  def create_message_event(conversation, actor_id, actor_type, body) do
    conversation
    |> save_message_event(actor_id, actor_type, body)
    |> announce_saved_message(conversation, actor_type)
  end

  @doc """
  Tells every open conversation page with this artist that the artist's
  profile or account has just changed ({:artist_changed, artist_id}), so
  the pages can show it at once: the buyer's warning, the vendor's
  read-only notice. Called after the commit by
  Artists.soft_delete_artist/1 (profile removed),
  Artists.hide_artist_of_suspended_user/1 (account suspended) and
  Accounts.restore_user/1 (account back: the warning goes).
  """
  def announce_artist_changed(artist_id) do
    conversation_ids =
      Conversation
      |> where([c], c.artist_id == ^artist_id)
      |> select([c], c.id)
      |> Repo.all()

    Enum.each(conversation_ids, fn conversation_id ->
      broadcast_to_conversation(conversation_id, {:artist_changed, artist_id})
    end)
  end

  # The saving part of create_message_event/4: the message, and in the
  # same transaction the conversation's new time (record_new_event/2).
  defp save_message_event(conversation, actor_id, actor_type, body) do
    Repo.transact(fn ->
      saved =
        %ConversationEvent{event_type: :message}
        |> ConversationEvent.message_changeset(%{
          conversation_id: conversation.id,
          actor_id: actor_id,
          actor_type: actor_type,
          body: body
        })
        |> Repo.insert()

      with {:ok, event} <- saved do
        record_new_event(conversation.id, actor_type)
        {:ok, event}
      end
    end)
  end

  # The telling part of create_message_event/4, once the message is
  # saved (and its transaction, if any, committed). Passes an error on.
  defp announce_saved_message(saved, conversation, actor_type) do
    case saved do
      {:ok, conv_event} ->
        # Notify the conversation thread (for the live chat view).
        broadcast_to_conversation(conversation.id, {:new_message, conv_event})

        # Notify the recipient(s) inbox so the unread dot appears.
        case actor_type do
          :buyer ->
            # Buyer sent the message — notify the artist's user inbox.
            artist_user_id = conversation.artist.user_id
            broadcast_to_user(artist_user_id, {:conversation_updated, conv_event})

          :vendor ->
            # Vendor sent the message — notify the buyer's inbox.
            conversation = Repo.preload(conversation, [:buyer])
            broadcast_to_user(conversation.buyer_id, {:conversation_updated, conv_event})

          :system ->
            # For system conversations notify only the single owner (user_id).
            # For order conversations notify both buyer and artist.
            if conversation.conversation_type == :system do
              broadcast_to_user(conversation.user_id, {:conversation_updated, conv_event})
            else
              conversation = Repo.preload(conversation, [:buyer, :artist])
              broadcast_to_user(conversation.buyer_id, {:conversation_updated, conv_event})
              broadcast_to_user(conversation.artist.user_id, {:conversation_updated, conv_event})
            end
        end

        {:ok, conv_event}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Records that something new happened in the conversation (a message or
  an order event), so it shows as unread: moves `last_event_at` to now.

  Call it inside the transaction that saves the event, after the save
  (save_message_event/4, Orders' insert_order_event/2 and create_order/4):
  the event and the new time then become visible together.

  The person who acted (actor_type :buyer or :vendor) has of course seen
  their own event, so their read time moves to now too (audit C-11),
  but only if they had read everything before it. A vendor can confirm
  an order from the Sales page without opening the conversation: an
  unseen message from the buyer there must stay unread for them.

  For :system (the platform: admin changes, platform messages) only
  `last_event_at` moves: it is new for everyone.

  One event at a time: it locks the conversation's row, so of two events
  saved at the same moment the second one waits until the first has
  committed and then sees its time. The lock is FOR NO KEY UPDATE, not
  FOR UPDATE: saving an event already takes a light lock on its
  conversation (the foreign key), and FOR UPDATE would wait for that
  lock in the other transaction, and that one for ours: a deadlock.
  The conversation is always the last row locked (after the artist's
  and the order's), as the lock order in artists.ex asks.
  """
  def record_new_event(conversation_id, actor_type) do
    Repo.transact(fn ->
      conversation =
        Conversation
        |> where([c], c.id == ^conversation_id)
        |> lock("FOR NO KEY UPDATE")
        |> Repo.one()

      if conversation do
        # Read after the lock: later than any event already recorded.
        now = DateTime.utc_now()

        changes =
          case actor_type do
            :buyer ->
              own_read_time_change(:buyer_last_read_at, conversation, now)

            :vendor ->
              own_read_time_change(:vendor_last_read_at, conversation, now)

            :system ->
              []
          end

        Repo.update_all(
          from(c in Conversation, where: c.id == ^conversation_id),
          set: [{:last_event_at, now} | changes]
        )
      end

      {:ok, :recorded}
    end)

    :ok
  end

  # The actor's read time moves to `now` if they had read everything:
  # nothing happened before (last_event_at nil), or they read at or
  # after the last event. A read time that is nil (never opened) stays.
  defp own_read_time_change(read_time_field, conversation, now) do
    last_event_at = conversation.last_event_at
    read_at = Map.fetch!(conversation, read_time_field)

    had_read_everything =
      is_nil(last_event_at) or
        (not is_nil(read_at) and DateTime.compare(read_at, last_event_at) != :lt)

    if had_read_everything, do: [{read_time_field, now}], else: []
  end

  @doc """
  Marks a conversation as read for the given role (:buyer, :vendor, or :user),
  then broadcasts {:marked_read, conversation_id} to the user's inbox topic
  so the unread dot disappears in real time.

  :user is used for system conversations — it maps to buyer_last_read_at,
  which is repurposed as the single-user read timestamp for that type.
  """
  def mark_conversation_read(conversation, role, user_id) do
    now = DateTime.utc_now()

    # :user is the role for system conversations; reuses buyer_last_read_at
    # since there is no vendor side in that context.
    field =
      case role do
        :buyer -> :buyer_last_read_at
        :vendor -> :vendor_last_read_at
        :user -> :buyer_last_read_at
      end

    # An update by id, not through the page's copy of the conversation:
    # that copy may be old, and if the conversation is gone meanwhile
    # this updates nothing instead of crashing the page.
    Repo.update_all(
      from(c in Conversation, where: c.id == ^conversation.id),
      set: [{field, now}]
    )

    # Tell the user's pages: the inbox removes this conversation's dot,
    # the header badge checks again whether any unread remain.
    broadcast_to_user(user_id, {:marked_read, conversation.id})

    :ok
  end

  # ── Unread ──────────────────────────────────────────────────────────
  #
  # A conversation is unread for one side when something happened in it
  # (last_event_at is set) after that side last opened it, or that side
  # never opened it (its read time is nil). Each side has its own read
  # time: buyer_last_read_at and vendor_last_read_at; the platform inbox
  # (a :system conversation, with one owner in user_id) reuses
  # buyer_last_read_at.
  #
  # The conditions below are Ecto "dynamic" expressions: pieces of a
  # where clause built separately and then combined with `or`
  # (unread_for_user/2). Only :active conversations count: an archived
  # thread shouldn't keep surfacing the dot.

  defp unread_as_buyer(user_id) do
    dynamic(
      [c],
      c.buyer_id == ^user_id and not is_nil(c.last_event_at) and
        (is_nil(c.buyer_last_read_at) or c.last_event_at > c.buyer_last_read_at)
    )
  end

  # Someone without an artist profile is never unread as a vendor.
  defp unread_as_vendor(nil), do: dynamic([c], false)

  defp unread_as_vendor(artist_id) do
    dynamic(
      [c],
      c.artist_id == ^artist_id and not is_nil(c.last_event_at) and
        (is_nil(c.vendor_last_read_at) or c.last_event_at > c.vendor_last_read_at)
    )
  end

  defp unread_in_platform_inbox(user_id) do
    dynamic(
      [c],
      c.user_id == ^user_id and c.conversation_type == :system and
        not is_nil(c.last_event_at) and
        (is_nil(c.buyer_last_read_at) or c.last_event_at > c.buyer_last_read_at)
    )
  end

  # Unread for this user in any role: as buyer, as vendor (artist_id is
  # nil if they have no artist profile) or in their platform inbox.
  defp unread_for_user(user_id, artist_id) do
    dynamic(
      [c],
      ^unread_as_buyer(user_id) or ^unread_as_vendor(artist_id) or
        ^unread_in_platform_inbox(user_id)
    )
  end

  # The ids of the :active conversations that meet the condition.
  defp active_conversation_ids_where(condition) do
    Conversation
    |> with_status(:active)
    |> where(^condition)
    |> select([c], c.id)
    |> Repo.all()
  end

  @doc """
  Returns true if the user has any unread conversation: as buyer, as
  vendor (artist_id is nil if they have no artist profile) or in their
  platform inbox. One query; the header's red dot (UserAuth's
  :load_unread_badge) asks it on every page.
  """
  def has_unread_conversations?(user_id, artist_id) do
    Conversation
    |> with_status(:active)
    |> where(^unread_for_user(user_id, artist_id))
    |> Repo.exists?()
  end

  @doc """
  Returns the ids of all the user's unread conversations, in every role
  (see has_unread_conversations?/2). The inbox page's dots.
  """
  def list_unread_conversation_ids(user_id, artist_id) do
    active_conversation_ids_where(unread_for_user(user_id, artist_id))
  end

  @doc """
  Returns the ids of the conversations unread for this user as buyer.
  """
  def list_unread_conversation_ids_for_buyer(user_id) do
    active_conversation_ids_where(unread_as_buyer(user_id))
  end

  @doc """
  Returns the ids of the conversations unread for this artist (vendor).
  """
  def list_unread_conversation_ids_for_artist(artist_id) do
    active_conversation_ids_where(unread_as_vendor(artist_id))
  end

  @doc """
  Returns the ids of the user's unread system conversations (the
  platform inbox).
  """
  def list_unread_system_conversation_ids_for_user(user_id) do
    active_conversation_ids_where(unread_in_platform_inbox(user_id))
  end

  @doc """
  Returns all system conversations for a user, sorted most-recently-active first.
  Typically at most one per user, but the function returns a list for flexibility.
  Scoped to status: :active, same as the other list_conversations_for_*/1 functions.
  """
  def list_system_conversations_for_user(user_id) do
    Conversation
    |> where([c], c.user_id == ^user_id and c.conversation_type == :system)
    |> with_status(:active)
    |> order_by([c], desc_nulls_last: c.last_event_at)
    |> Repo.all()
  end

  @doc """
  Finds the existing system conversation for a user, or creates one if it
  doesn't exist yet. System conversations are created lazily — the first time
  the platform needs to send a message to a user.

  Returns {:ok, conversation} in both cases.
  """
  def get_or_create_system_conversation(user_id) do
    case Repo.get_by(Conversation, user_id: user_id, conversation_type: :system) do
      %Conversation{} = conv ->
        {:ok, conv}

      nil ->
        %Conversation{}
        |> Conversation.system_changeset(%{user_id: user_id})
        |> Repo.insert()
    end
  end

  @doc """
  Posts a platform-generated message into a system conversation on behalf of
  the platform (actor_type: :system). Triggers the unread dot for the recipient.

  This is the only way messages should be posted to system conversations —
  users cannot reply to the platform inbox.
  """
  def post_system_message(%Conversation{conversation_type: :system} = conversation, body) do
    create_message_event(conversation, nil, :system, body)
  end

  def preload_participants(conversation) do
    Repo.preload(conversation, [:buyer, artist: [:artist_images, :user]])
  end

  @doc """
  Marks a conversation as :archived — hides/mutes it from both participants
  (see get_conversation/1, list_conversations_for_buyer/1, etc.) without
  destroying its message history. Conversations are never hard-deleted under
  normal circumstances — see hard_delete_conversation_dev/1 for the rare,
  dev/testing-only exception.
  """
  def soft_delete_conversation(%Conversation{} = conversation) do
    conversation
    |> Conversation.status_changeset(%{status: :archived})
    |> Repo.update()
  end

  @doc """
  Reverses soft_delete_conversation/1, setting status back to :active.

  Refuses (returns {:error, :already_active}) if the conversation is
  currently :active — restoring is meant to bring an archived conversation
  back into view, not silently no-op on a live one while still reporting
  success.
  """
  def restore_conversation(%Conversation{status: :active}), do: {:error, :already_active}

  def restore_conversation(%Conversation{} = conversation) do
    conversation
    |> Conversation.status_changeset(%{status: :active})
    |> Repo.update()
  end

  @doc """
  Gets a single conversation event by its ID. Returns nil if not found.
  """
  def get_conv_event(id), do: Repo.get(ConversationEvent, id)

  @doc """
  Soft-deletes a message the given user sent — sets its status to :deleted,
  which hides its body from the thread while leaving a "message deleted"
  placeholder in place (see ConversationLive.Show) so a reply pointing at it
  doesn't lose context.

  Only event_type: :message rows are deletable this way, and only by the
  user who sent them — :status_change events are the order's audit trail
  and are never deletable by anyone through this function.

  A vendor whose artist profile has been removed can't delete their
  messages either ({:error, :artist_removed}; see create_message_event/4).
  """
  def soft_delete_event(
        %ConversationEvent{event_type: :message, actor_id: actor_id} = event,
        user_id
      )
      when actor_id == user_id do
    Repo.transact(fn ->
      # Under a shared lock, as in create_message_event/4.
      if event.actor_type == :vendor and
           Artists.removed_with_share_lock?(conversation_artist_id(event.conversation_id)) do
        {:error, :artist_removed}
      else
        event
        |> ConversationEvent.delete_changeset(%{status: :deleted})
        |> Repo.update()
      end
    end)
  end

  def soft_delete_event(%ConversationEvent{event_type: :message}, _user_id),
    do: {:error, :not_owner}

  def soft_delete_event(%ConversationEvent{}, _user_id), do: {:error, :not_a_message}

  # The artist id of the conversation with this id (nil for a system
  # conversation, or one that no longer exists).
  defp conversation_artist_id(conversation_id) do
    Conversation
    |> where([c], c.id == ^conversation_id)
    |> select([c], c.artist_id)
    |> Repo.one()
  end

  if Mix.env() != :prod do
    # Here, not at the top: only this dev-only function uses them, so in
    # a :prod build they would be unused aliases (a warning).
    alias ArtsyNeighbor.Accounts.Scope
    alias ArtsyNeighbor.Artists.Artist
    alias ArtsyNeighbor.Orders.Order

    @doc """
    DEV/TEST ONLY: Hard-deletes one of the vendor's own customer
    conversations and all its messages (the inbox's ✕ button). Never
    compiled into a :prod build — see the Mix.env/0 guard around this
    function's definition. To be removed completely before launch
    (`NOTES.md`, "Before public launch").

    The scope comes first, as in `Orders` and `Products`: only the
    conversation's own artist may delete it. The row is looked up as it
    is now and locked for the rest of the transaction, so an order
    can't be added to it meanwhile.

    Returns:
      * `{:ok, conversation}`
      * `{:error, :not_found}`: no such conversation (perhaps already
        deleted in another tab), someone else's, a missing id, or a
        scope without an artist profile
      * `{:error, :has_orders}`: an order belongs to this conversation.
        Deleting would fail in the database (`orders.conversation_id`
        has no cascade), and orders, with their reviews, are not test
        clutter to clear with one click.
    """
    def hard_delete_conversation_dev(%Scope{artist: %Artist{} = artist}, conversation_id)
        when is_integer(conversation_id) do
      Repo.transact(fn ->
        conversation =
          Conversation
          |> where([c], c.id == ^conversation_id and c.artist_id == ^artist.id)
          |> lock("FOR UPDATE")
          |> Repo.one()

        cond do
          conversation == nil ->
            {:error, :not_found}

          Repo.exists?(from o in Order, where: o.conversation_id == ^conversation.id) ->
            {:error, :has_orders}

          true ->
            Repo.delete_all(
              from e in ConversationEvent, where: e.conversation_id == ^conversation.id
            )

            Repo.delete(conversation)
        end
      end)
    end

    def hard_delete_conversation_dev(_scope, _conversation_id), do: {:error, :not_found}
  end
end
