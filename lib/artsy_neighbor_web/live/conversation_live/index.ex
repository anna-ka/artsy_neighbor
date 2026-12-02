defmodule ArtsyNeighborWeb.ConversationLive.Index do
  use ArtsyNeighborWeb, :live_view

  alias ArtsyNeighborWeb.UnexpectedEvent

  # This page handles the inbox badge messages itself (see handle_info
  # below), so it doesn't need the shared fallbacks from ArtsyNeighborWeb.
  @handles_badge_messages true

  # True in dev and test, false on the deployed site. Read once, while
  # compiling: a release has no Mix, so `Mix.env()` must never run inside
  # a function or a template, which run when the page is used.
  # The template gets it as the assign `@show_dev_tools` (set in mount):
  # inside a template `@name` means an assign, not this attribute. (A
  # function returning @dev_tools would also work, but in a :prod build
  # the type checker sees it is always false and warns that the button
  # can never show.)
  @dev_tools Mix.env() != :prod

  alias ArtsyNeighbor.Artists
  alias ArtsyNeighbor.Conversations
  alias ArtsyNeighbor.Images

  def mount(_params, _session, socket) do
    user = socket.assigns.current_scope.user
    artist = socket.assigns.current_scope.artist

    if connected?(socket) do
      Conversations.subscribe_to_user_conversations(user.id)
    end

    # Load unread conversation IDs from the DB so the dots survive page navigation.
    buyer_unread = Conversations.list_unread_conversation_ids_for_buyer(user.id)

    vendor_unread =
      if artist do
        Conversations.list_unread_conversation_ids_for_artist(artist.id)
      else
        []
      end

    system_unread = Conversations.list_unread_system_conversation_ids_for_user(user.id)

    # Merge all three lists into a MapSet (no duplicates, fast membership checks).
    all_unread = MapSet.new(buyer_unread ++ vendor_unread ++ system_unread)

    socket =
      socket
      # convs_with_new drives the per-conversation dots in the list.
      |> assign(:convs_with_new, all_unread)
      # has_unread_messages drives the nav badge in the layout.
      |> assign(:has_unread_messages, not Enum.empty?(all_unread))
      # Populated in handle_params; initialised here to avoid assign errors on first render.
      |> assign(:system_conversations, [])
      # The dev-only delete button (see @dev_tools above).
      |> assign(:show_dev_tools, @dev_tools)

    {:ok, socket}
  end

  def handle_params(_params, _uri, socket) do
    current_user = socket.assigns.current_scope.user
    convs_with_new = socket.assigns.convs_with_new

    conversations_as_buyer =
      Conversations.list_conversations_for_buyer(current_user.id)
      |> sort_unread_first(convs_with_new)

    conversations_as_vendor =
      if socket.assigns.current_scope.artist do
        Conversations.list_conversations_for_artist(socket.assigns.current_scope.artist.id)
        |> sort_unread_first(convs_with_new)
      else
        []
      end

    system_conversations =
      Conversations.list_system_conversations_for_user(current_user.id)

    {:noreply,
     socket
     |> assign(:conversations_as_buyer, conversations_as_buyer)
     |> assign(:conversations_as_vendor, conversations_as_vendor)
     |> assign(:system_conversations, system_conversations)}
  end

  # Splits the list into two groups — unread first, then read — while preserving
  # the last_event_at ordering within each group.
  defp sort_unread_first(conversations, convs_with_new) do
    {unread, read} =
      Enum.split_with(conversations, fn c -> MapSet.member?(convs_with_new, c.id) end)

    unread ++ read
  end

  def handle_info({:new_conversation, conversation}, socket) do
    conversation = Conversations.preload_participants(conversation)

    {:noreply,
     update(socket, :conversations_as_vendor, fn current_list -> [conversation | current_list] end)}
  end

  def handle_info({:conversation_updated, event}, socket) do
    # A new message arrived — add this conversation to the unread set.
    updated_set = MapSet.put(socket.assigns.convs_with_new, event.conversation_id)

    {:noreply,
     socket
     |> assign(:convs_with_new, updated_set)
     |> assign(:has_unread_messages, true)}
  end

  def handle_info({:marked_read, conversation_id}, socket) do
    # The user opened this conversation — remove it from the unread set.
    updated_set = MapSet.delete(socket.assigns.convs_with_new, conversation_id)

    {:noreply,
     socket
     |> assign(:convs_with_new, updated_set)
     |> assign(:has_unread_messages, not Enum.empty?(updated_set))}
  end

  # The dev-only delete button's handler. In a :prod build it isn't
  # compiled at all. To be removed before launch (NOTES.md, "Before
  # public launch").
  if @dev_tools do
    # Here, not at the top: only the dev delete uses it, so in a :prod
    # build it would be an unused alias (a warning).
    alias ArtsyNeighborWeb.Params

    # Takes the conversation out of the vendor's list and out of the
    # unread set, so its dot, and the header's badge if it was the last
    # unread one, go too. (Before the handler: Elixir wants all
    # handle_event clauses next to each other.)
    defp remove_conversation_from_page(socket, conversation_id) do
      conversations =
        Enum.reject(socket.assigns.conversations_as_vendor, fn conversation ->
          conversation.id == conversation_id
        end)

      convs_with_new = MapSet.delete(socket.assigns.convs_with_new, conversation_id)

      socket
      |> assign(:conversations_as_vendor, conversations)
      |> assign(:convs_with_new, convs_with_new)
      |> assign(:has_unread_messages, not Enum.empty?(convs_with_new))
    end

    def handle_event("hard_delete_conversation_dev", %{"id" => id}, socket) do
      # nil for a forged id; the context then answers :not_found.
      conversation_id = Params.parse_id(id)
      scope = socket.assigns.current_scope

      case Conversations.hard_delete_conversation_dev(scope, conversation_id) do
        {:ok, _conversation} ->
          {:noreply, remove_conversation_from_page(socket, conversation_id)}

        # Already gone (deleted in another tab), or never this vendor's
        # (then it isn't on the page, and removing it changes nothing).
        {:error, :not_found} ->
          {:noreply, remove_conversation_from_page(socket, conversation_id)}

        {:error, :has_orders} ->
          {:noreply,
           put_flash(socket, :error, "This conversation has an order, so it can't be deleted.")}
      end
    end
  end

  # Any other event, for example a forged one, is logged and ignored
  # instead of crashing the page. On the deployed site this is the page's
  # only handle_event: the dev delete above isn't compiled there.
  def handle_event(event, _params, socket) do
    UnexpectedEvent.reply(socket, __MODULE__, event)
  end

  # Formats last_event_at for display in the inbox list:
  # - nil            → "No messages yet"
  # - today          → "2:34 PM"
  # - this year      → "Apr 12"
  # - older          → "Apr 12, 2025"
  defp format_last_event_at(nil), do: "No messages yet"

  defp format_last_event_at(dt) do
    timezone = Application.fetch_env!(:artsy_neighbor, :timezone)
    # Convert from UTC to local time before formatting.
    local = DateTime.shift_zone!(dt, timezone)
    today = DateTime.now!(timezone) |> DateTime.to_date()
    date = DateTime.to_date(local)

    cond do
      date == today -> Calendar.strftime(local, "%I:%M %p")
      date.year == today.year -> Calendar.strftime(local, "%b %-d")
      true -> Calendar.strftime(local, "%b %-d, %Y")
    end
  end

  defp platform_name, do: ArtsyNeighbor.platform_name()

  def render(assigns) do
    ~H"""
    <Layouts.artsy_main
      flash={@flash}
      nav_categories={@nav_categories}
      current_scope={@current_scope}
      has_unread={@has_unread_messages}
      pending_reviews_as_buyer={@pending_reviews_as_buyer}
      pending_reviews_as_vendor={@pending_reviews_as_vendor}
    >
      <div class="max-w-2xl mx-auto px-4 py-8">
        <h1 class="text-2xl font-bold mb-6 text-base-content">Your Messages</h1>

        <%!-- Platform inbox — shown whenever a system conversation exists --%>
        <section :if={@system_conversations != []} class="mb-8">
          <h2 class="text-xs font-semibold uppercase tracking-widest text-base-content/50 mb-3">
            From the Platform
          </h2>
          <ul class="divide-y divide-base-200">
            <li :for={conversation <- @system_conversations} id={"conv-system-#{conversation.id}"}>
              <.link
                navigate={~p"/messages/#{conversation.id}"}
                class="flex items-center gap-4 py-3 px-2 rounded-lg no-underline hover:bg-base-200 transition-colors"
              >
                <div class="avatar placeholder">
                  <div class="w-12 h-12 rounded-full bg-primary/10 text-primary flex items-center justify-center">
                    <span class="text-lg font-bold">✦</span>
                  </div>
                </div>
                <div class="flex-1 min-w-0">
                  <p class="font-semibold text-base-content">{platform_name()}</p>
                  <p class="text-xs text-base-content/50">
                    {format_last_event_at(conversation.last_event_at)}
                  </p>
                </div>
                <span
                  :if={MapSet.member?(@convs_with_new, conversation.id)}
                  class="badge badge-error badge-xs"
                ></span>
              </.link>
            </li>
          </ul>
        </section>

        <%!-- Buying section --%>
        <section class="mb-8">
          <h2 class="text-xs font-semibold uppercase tracking-widest text-base-content/50 mb-3">
            Buying
          </h2>
          <ul class="divide-y divide-base-200">
            <li :for={conversation <- @conversations_as_buyer} id={"conv-buyer-#{conversation.id}"}>
              <.link
                navigate={~p"/messages/#{conversation.id}"}
                class="flex items-center gap-4 py-3 px-2 rounded-lg no-underline hover:bg-base-200 transition-colors"
              >
                <div class="avatar">
                  <div class="w-12 h-12 rounded-full">
                    <img src={
                      Images.first_url(
                        conversation.artist.artist_images,
                        :thumb,
                        Images.placeholder(:artist)
                      )
                    } />
                  </div>
                </div>
                <div class="flex-1 min-w-0">
                  <p class="font-semibold text-base-content truncate">
                    {conversation.artist.nickname}
                  </p>
                  <%!-- See the warning in ConversationLive.Show (audit S-8). --%>
                  <p
                    :if={Artists.warning_for_buyers(conversation.artist) == :profile_removed}
                    class="text-sm font-semibold text-warning-content bg-warning rounded px-2 inline-block"
                  >
                    Profile removed — please be careful
                  </p>
                  <p
                    :if={Artists.warning_for_buyers(conversation.artist) == :account_problem}
                    class="text-sm font-semibold text-warning-content bg-warning rounded px-2 inline-block"
                  >
                    Account problem — please be careful
                  </p>
                  <p class="text-xs text-base-content/50">
                    {format_last_event_at(conversation.last_event_at)}
                  </p>
                </div>
                <span
                  :if={MapSet.member?(@convs_with_new, conversation.id)}
                  class="badge badge-error badge-xs"
                ></span>
              </.link>
            </li>
          </ul>
          <p :if={@conversations_as_buyer == []} class="text-base-content/50 text-sm py-3 px-2">
            No conversations yet. Browse artists and send a message!
          </p>
        </section>

        <%!-- Selling section — vendors only --%>
        <section :if={@current_scope.artist}>
          <h2 class="text-xs font-semibold uppercase tracking-widest text-base-content/50 mb-3">
            Selling
          </h2>
          <ul class="divide-y divide-base-200">
            <li
              :for={conversation <- @conversations_as_vendor}
              id={"conv-vendor-#{conversation.id}"}
              class="flex items-center gap-4 py-3 px-2"
            >
              <.link
                navigate={~p"/messages/#{conversation.id}"}
                class="flex items-center gap-4 flex-1 rounded-lg no-underline hover:bg-base-200 transition-colors"
              >
                <div class="avatar placeholder">
                  <div class="w-12 h-12 rounded-full bg-base-300 text-base-content">
                    <span class="text-lg font-bold">
                      {String.first(conversation.buyer.username)}
                    </span>
                  </div>
                </div>
                <div class="flex-1 min-w-0">
                  <p class="font-semibold text-base-content truncate">
                    {conversation.buyer.username}
                  </p>
                  <p class="text-xs text-base-content/50">
                    {format_last_event_at(conversation.last_event_at)}
                  </p>
                </div>
                <span
                  :if={MapSet.member?(@convs_with_new, conversation.id)}
                  class="badge badge-error badge-xs"
                ></span>
              </.link>
              <button
                :if={@show_dev_tools}
                phx-click="hard_delete_conversation_dev"
                phx-value-id={conversation.id}
                class="btn btn-xs btn-ghost text-error"
              >
                ✕
              </button>
            </li>
          </ul>
          <p :if={@conversations_as_vendor == []} class="text-base-content/50 text-sm py-3 px-2">
            No customer conversations yet.
          </p>
        </section>
      </div>
    </Layouts.artsy_main>
    """
  end
end
