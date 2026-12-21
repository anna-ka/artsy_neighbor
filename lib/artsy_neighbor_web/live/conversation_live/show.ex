defmodule ArtsyNeighborWeb.ConversationLive.Show do
  use ArtsyNeighborWeb, :live_view

  alias ArtsyNeighborWeb.UnexpectedEvent

  alias ArtsyNeighbor.Conversations
  alias ArtsyNeighbor.Images
  alias ArtsyNeighbor.Orders
  alias ArtsyNeighbor.Orders.Order
  alias ArtsyNeighbor.Orders.OrderItem
  alias ArtsyNeighbor.Conversations.ConversationEvent
  alias ArtsyNeighbor.Products
  alias ArtsyNeighbor.Products.Product
  alias ArtsyNeighbor.Reviews
  alias ArtsyNeighbor.Artists
  alias ArtsyNeighbor.RateLimit

  import ArtsyNeighborWeb.CustomComponents, only: [button_artsy: 1]
  import ArtsyNeighborWeb.Params, only: [parse_id: 1, parse_text: 1, form_fields: 1]

  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       message_key: 0,
       schedule_pickup_order_id: nil,
       add_item_order_id: nil,
       vendor_products: []
     )}
  end

  def handle_params(%{"id" => id}, _uri, socket) do
    case Conversations.get_conversation(id) do
      nil ->
        {:noreply,
         socket
         |> put_flash(:error, "Conversation not found.")
         |> push_navigate(to: ~p"/")}

      conversation ->
        current_user = socket.assigns.current_scope.user
        artist = socket.assigns.current_scope.artist

        is_system = conversation.conversation_type == :system

        authorized =
          (is_system && conversation.user_id == current_user.id) or
            (not is_system && conversation.buyer_id == current_user.id) or
            (not is_system && artist && artist.id == conversation.artist_id)

        if authorized do
          conversation = Conversations.get_conversation_with_participants(conversation.id)

          {current_role, other_name, other_thumbnail} =
            if is_system do
              platform = ArtsyNeighbor.platform_name()
              {:user, platform, nil}
            else
              role = if current_user.id == conversation.buyer_id, do: :buyer, else: :vendor

              {name, thumb} =
                if role == :buyer do
                  {conversation.artist.nickname,
                   Images.first_url(conversation.artist.artist_images, :thumb)}
                else
                  buyer = conversation.buyer
                  {buyer.username, nil}
                end

              {role, name, thumb}
            end

          if connected?(socket) do
            Conversations.subscribe_to_conversation(conversation.id)
            Conversations.mark_conversation_read(conversation, current_role, current_user.id)
          end

          msg_changeset =
            ConversationEvent.message_changeset(%ConversationEvent{event_type: :message}, %{})

          # The newest events only; "Show earlier messages" adds the
          # ones before them (show_earlier_messages below).
          {events, more_earlier} = Conversations.list_events_page(conversation.id)

          socket =
            socket
            |> stream(:messages, events)
            |> assign(:earliest_shown, List.first(events))
            |> assign(:more_earlier, more_earlier)
            |> assign(:conversation, conversation)
            |> assign(:is_system, is_system)
            |> assign(:current_role, current_role)
            |> assign(:other_name, other_name)
            |> assign(:other_thumbnail, other_thumbnail)
            |> assign(:can_report_buyer, can_report_buyer?(conversation, current_role))
            |> assign(:removed_vendor, removed_vendor?(conversation, current_role))
            |> assign(:buyer_warning, buyer_warning(conversation, current_role))
            |> assign(:form, to_form(msg_changeset))
            |> assign(
              :open_orders,
              if(is_system,
                do: [],
                else: Orders.list_open_orders_for_conversation(conversation.id)
              )
            )

          {:noreply, socket}
        else
          {:noreply,
           socket
           |> put_flash(:error, "You are not authorized to view this conversation.")
           |> push_navigate(to: ~p"/")}
        end
    end
  end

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
      <div class="max-w-5xl mx-auto px-4 py-6">
        <div class="grid grid-cols-1 lg:grid-cols-3 gap-6 items-start">
          <%!-- Left: chat panel --%>
          <div class="lg:col-span-2">
            <%!-- Conversation header. data-chat-keep (here, or on the
                 warning when one shows): when the conversation opens, the
                 list's scroll hook scrolls the page no further than this
                 element's top, so the person always sees who they write
                 to and, above all, a warning about the artist. --%>
            <div
              id="conversation-header"
              data-chat-keep={is_nil(@buyer_warning)}
              class="flex items-center gap-3 mb-6 pb-4 border-b border-base-200"
            >
              <div class="avatar placeholder">
                <div class="w-11 h-11 rounded-full overflow-hidden bg-base-300 flex items-center justify-center">
                  <%= if @is_system do %>
                    <span class="text-lg text-primary">✦</span>
                  <% else %>
                    <%= if @other_thumbnail do %>
                      <img src={@other_thumbnail} class="w-full h-full object-cover" />
                    <% else %>
                      <span class="text-lg font-bold text-base-content">
                        {String.first(@other_name)}
                      </span>
                    <% end %>
                  <% end %>
                </div>
              </div>
              <div>
                <h1 class="text-lg font-bold text-base-content">{@other_name}</h1>
                <p class="text-xs text-base-content/50">
                  <%= if @is_system do %>
                    Platform notifications
                  <% else %>
                    {if @current_role == :buyer, do: "Artist", else: "Buyer"}
                  <% end %>
                </p>
                <%!-- Harassment can happen in messages alone, without an order,
                     so the vendor can report the buyer from here too. --%>
                <.link
                  :if={@can_report_buyer}
                  navigate={
                    ~p"/flag/buyer/#{@conversation.buyer_id}?#{[return_to: ~p"/messages/#{@conversation.id}", return_label: "Conversation"]}"
                  }
                  class="text-xs text-base-content/40 underline"
                >
                  Report a concern about this buyer
                </.link>
              </div>
            </div>

            <%!-- Warns the buyer when the artist's profile has been removed
                 from the site, or the artist's account suspended (audit
                 S-8; Artists.warning_for_buyers/1): they may still write,
                 but the artist can't answer, and should be treated with
                 care. --%>
            <div
              :if={@buyer_warning == :profile_removed}
              id="artist-removed-warning"
              data-chat-keep
              role="alert"
              class="alert alert-warning mb-6 text-base"
            >
              <p>
                <strong>This artist's profile has been removed from {ArtsyNeighbor.platform_name()}</strong>, and they can't reply here any more. Please be careful: don't send them money or personal details, and don't arrange to meet them. If anything about this worries you, please contact us.
              </p>
            </div>
            <div
              :if={@buyer_warning == :account_problem}
              id="artist-account-warning"
              data-chat-keep
              role="alert"
              class="alert alert-warning mb-6 text-base"
            >
              <p>
                <strong>There is a problem with this artist's account</strong>, so they can't read or answer messages here at the moment. Please be careful: don't send them money or personal details, and don't arrange to meet them. If anything about this worries you, please contact us.
              </p>
            </div>

            <%!-- Earlier messages. Outside the list: LiveView can't
                 remove a non-message element from a stream's list once
                 it is there, and this button goes away when all are
                 shown. --%>
            <div :if={@more_earlier} class="flex justify-center mb-3">
              <button
                type="button"
                id="show-earlier-messages"
                phx-click="show_earlier_messages"
                phx-disable-with="Loading…"
                class="btn btn-outline btn-sm"
              >
                Show earlier messages
              </button>
            </div>

            <%!-- Message thread --%>
            <ul
              id="msg-list"
              phx-update="stream"
              phx-hook="ScrollToBottom"
              class="flex flex-col gap-1 mb-6 overflow-y-auto max-h-[60vh]"
            >
              <%!-- data-mine: the person's own message or order action;
                   the list's scroll hook always scrolls down to those. --%>
              <li
                :for={{dom_id, message} <- @streams.messages}
                id={dom_id}
                data-mine={message.actor_type == @current_role}
              >
                <%= if message.event_type == :status_change or @is_system do %>
                  <%!-- Status-change events and all system-inbox messages render as
                       banners with linkify so URLs become clickable links. --%>
                  <div class="my-4 bg-secondary/10 border-l-4 border-secondary rounded-r-lg px-4 py-3 text-sm text-base-content whitespace-pre-wrap">
                    {linkify(message.body)}
                  </div>
                <% else %>
                  <% is_mine = message.actor_type == @current_role %>
                  <% is_deleted = message.status == :deleted %>
                  <% my_role_label = if @current_role == :buyer, do: "Buyer", else: "Artist" %>
                  <% other_role_label = if @current_role == :buyer, do: "Artist", else: "Buyer" %>
                  <div class={["chat", if(is_mine, do: "chat-end", else: "chat-start")]}>
                    <%= if !is_mine do %>
                      <div class="chat-image avatar">
                        <div class="w-8 rounded-full overflow-hidden bg-base-300 flex items-center justify-center">
                          <%= if @other_thumbnail do %>
                            <img src={@other_thumbnail} class="w-full h-full object-cover" />
                          <% else %>
                            <span class="text-xs font-bold text-base-content">
                              {String.first(@other_name)}
                            </span>
                          <% end %>
                        </div>
                      </div>
                    <% end %>
                    <div class="chat-header text-xs text-base-content/50 mb-0.5 flex items-center gap-2">
                      <span>
                        {if is_mine,
                          do: "You (#{my_role_label})",
                          else: "#{@other_name} (#{other_role_label})"}
                      </span>
                      <button
                        :if={is_mine and not is_deleted and not @removed_vendor}
                        phx-click="delete_message"
                        phx-value-id={message.id}
                        data-confirm="Delete this message?"
                        class="text-base-content/30 hover:text-error text-[10px]"
                      >
                        delete
                      </button>
                    </div>
                    <div class={[
                      "chat-bubble",
                      cond do
                        is_deleted -> "chat-bubble-neutral opacity-50 italic"
                        is_mine -> "chat-bubble-info"
                        true -> "chat-bubble-neutral"
                      end
                    ]}>
                      {if is_deleted, do: "Message deleted", else: message.body}
                    </div>
                    <div class="chat-footer opacity-50 text-xs mt-0.5">
                      {format_message_time(message.inserted_at)}
                    </div>
                  </div>
                <% end %>
              </li>
            </ul>

            <%!-- A vendor whose profile was removed can read but not write.
                 data-chat-end (here and on the compose area): on opening,
                 the list's scroll hook scrolls the page until this is on
                 the screen. --%>
            <div :if={@removed_vendor} data-chat-end class="border-t border-base-200 pt-4">
              <p id="removed-vendor-notice" class="text-base-content/70">
                {removed_vendor_message()}
              </p>
            </div>

            <%!-- Compose area — hidden for system conversations (users cannot reply to the platform) --%>
            <div
              :if={not @is_system and not @removed_vendor}
              data-chat-end
              class="border-t border-base-200 pt-4"
            >
              <.form
                for={@form}
                id={"new_msg-#{@message_key}"}
                phx-change="validate_msg"
                phx-submit="post_msg"
              >
                <div class="flex gap-2 items-end">
                  <div class="flex-1">
                    <%!-- The input's id changes with @message_key after each
                         send, so LiveView replaces it with a fresh, empty
                         input. With a fixed id it would keep the old element,
                         and LiveView never overwrites the value of the input
                         that has focus. phx-mounted puts focus back in the
                         new input, but only after a send (not on page load).
                         autocomplete="off": otherwise the browser offers
                         messages typed earlier as suggestions. --%>
                    <.input
                      field={@form[:body]}
                      id={"new_msg_body-#{@message_key}"}
                      phx-mounted={@message_key != 0 && JS.focus()}
                      type="text"
                      autocomplete="off"
                      placeholder="Type your message..."
                      phx-debounce="2000"
                      label=""
                    />
                  </div>
                  <button type="submit" class="btn btn-primary mb-2">Send</button>
                </div>
              </.form>
            </div>
          </div>

          <%!-- Right: order sidebar (only when there are open orders) --%>
          <div :if={length(@open_orders) > 0} class="lg:col-span-1">
            <div class="sticky top-4 flex flex-col gap-4">
              <h2 class="text-sm font-semibold text-base-content/60 uppercase tracking-wide">
                Open Orders
              </h2>
              <%= for order <- @open_orders do %>
                <div class="bg-base-200 rounded-xl p-4 flex flex-col gap-3">
                  <%!-- Items --%>
                  <ul class="flex flex-col gap-2">
                    <%= for item <- order.items do %>
                      <li class="flex items-center gap-3">
                        <div class="w-12 h-12 rounded-lg overflow-hidden bg-base-300 shrink-0">
                          <%= if thumb_url = Images.first_url(item.product && item.product.product_images, :thumb) do %>
                            <img
                              src={thumb_url}
                              alt={item.product_title}
                              class="w-full h-full object-cover"
                            />
                          <% else %>
                            <div class="w-full h-full flex items-center justify-center text-base-content/30 text-xs">
                              ?
                            </div>
                          <% end %>
                        </div>
                        <div class="flex-1 flex items-center justify-between gap-1 min-w-0">
                          <span class="text-sm text-base-content leading-tight truncate">
                            {item.product_title}
                          </span>
                          <div class="flex items-center gap-1 shrink-0">
                            <button
                              phx-click="remove_order_item"
                              phx-value-order-id={order.id}
                              phx-value-item-id={item.id}
                              class="btn btn-ghost btn-xs text-base-content/50 hover:text-error"
                              title={
                                if item.quantity == 1, do: "Remove item", else: "Decrease quantity"
                              }
                            >
                              −
                            </button>
                            <span class="text-sm font-medium w-4 text-center">{item.quantity}</span>
                            <%!-- No "+" for a one-of-a-kind work: there is only one of it. --%>
                            <button
                              :if={!(item.product && item.product.unique_work)}
                              phx-click="increment_order_item"
                              phx-value-order-id={order.id}
                              phx-value-item-id={item.id}
                              class="btn btn-ghost btn-xs text-base-content/50 hover:text-primary"
                              title="Increase quantity"
                            >
                              +
                            </button>
                          </div>
                        </div>
                      </li>
                    <% end %>
                  </ul>

                  <%!-- Total + status --%>
                  <div class="flex items-center justify-between">
                    <span class="font-bold text-base-content">
                      CA${Decimal.to_string(order.total)}
                    </span>
                    <span class={[
                      "badge badge-sm",
                      order.status == :requested && "badge-warning",
                      order.status == :confirmed && "badge-success"
                    ]}>
                      {order.status}
                    </span>
                  </div>

                  <%!-- Pickup details — visible to both roles when scheduled --%>
                  <div
                    :if={order.status == :confirmed && order.pickup_scheduled_at != nil}
                    class="bg-base-100 rounded-lg p-3 flex flex-col gap-1"
                  >
                    <p class="text-xs font-semibold text-base-content/60 mb-0.5">
                      {if order.pickup_date || order.pickup_time,
                        do: "Pick-up Scheduled",
                        else: "Pick-up Info"}
                    </p>
                    <p :if={order.pickup_date} class="text-xs text-base-content/80">
                      <span class="font-medium">Date:</span> {order.pickup_date}
                    </p>
                    <p :if={order.pickup_time} class="text-xs text-base-content/80">
                      <span class="font-medium">Time:</span> {order.pickup_time}
                    </p>
                    <p class="text-xs text-base-content/80">
                      <span class="font-medium">Address:</span> {order.pickup_address}
                    </p>
                    <p :if={order.pickup_instructions} class="text-xs text-base-content/80">
                      <span class="font-medium">Notes:</span> {order.pickup_instructions}
                    </p>
                  </div>

                  <%!-- Complete purchase — buyer only, available once the vendor has confirmed.
                       Always visible here (not just in the chat message) so the buyer isn't
                       stuck hunting through the conversation for the link. --%>
                  <div
                    :if={
                      @current_role == :buyer && order.status == :confirmed && order.complete_token
                    }
                    class="bg-base-100 rounded-lg p-3 flex flex-col gap-2"
                  >
                    <p class="text-xs text-base-content/70">
                      Only tap this once you've received your item(s) in hand and are ready to pay — it will initiate payment.
                    </p>
                    <.button_artsy
                      variant="primary"
                      size="sm"
                      navigate={~p"/orders/#{order.id}/complete-purchase/#{order.complete_token}"}
                    >
                      Complete Purchase — CA${Decimal.to_string(order.total)}
                    </.button_artsy>
                  </div>

                  <%!-- Vendor actions --%>
                  <div :if={@current_role == :vendor} class="flex flex-col gap-2">
                    <.button_artsy
                      :if={order.status == :requested}
                      variant="primary"
                      size="sm"
                      phx-click="confirm_order"
                      phx-value-id={order.id}
                    >
                      Confirm Order
                    </.button_artsy>

                    <%!-- Schedule / reschedule pick-up (confirmed orders, vendor) --%>
                    <div :if={order.status == :confirmed}>
                      <%= if @schedule_pickup_order_id == order.id do %>
                        <form
                          phx-submit="submit_schedule"
                          class="flex flex-col gap-2 bg-base-100 rounded-lg p-3"
                        >
                          <p class="text-xs font-semibold text-base-content/70">
                            {if order.pickup_scheduled_at,
                              do: "Reschedule Pick-up",
                              else: "Schedule Pick-up"}
                          </p>
                          <p class="text-[11px] text-base-content/50 -mt-1">
                            Date and time are optional — leave blank if you already agreed on a time in chat.
                          </p>
                          <%!-- Sent with the form, like the order id on every other
                               order button; submit_schedule checks it again. --%>
                          <input type="hidden" name="schedule[order_id]" value={order.id} />
                          <input
                            type="date"
                            name="schedule[date]"
                            min={min_pickup_date()}
                            class="input input-bordered input-sm w-full"
                          />
                          <input
                            type="time"
                            name="schedule[time]"
                            class="input input-bordered input-sm w-full"
                          />
                          <input
                            type="text"
                            name="schedule[address]"
                            placeholder="Pick-up address"
                            required
                            maxlength={Order.max_length(:pickup_address)}
                            value={default_pickup_address(order, @current_scope.artist)}
                            class="input input-bordered input-sm w-full"
                          />
                          <textarea
                            name="schedule[instructions]"
                            placeholder="Special instructions (optional)"
                            rows="2"
                            maxlength={Order.max_length(:pickup_instructions)}
                            class="textarea textarea-bordered textarea-sm w-full"
                          >{default_pickup_instructions(order, @current_scope.artist)}</textarea>
                          <label class="flex items-center gap-2 text-xs text-base-content/60">
                            <input
                              type="checkbox"
                              name="schedule[save_default]"
                              value="true"
                              class="checkbox checkbox-xs"
                            /> Save as my default pickup info
                          </label>
                          <div class="flex gap-2">
                            <button type="submit" class="btn btn-primary btn-sm flex-1">Send</button>
                            <button
                              type="button"
                              phx-click="cancel_schedule"
                              class="btn btn-ghost btn-sm"
                            >
                              Cancel
                            </button>
                          </div>
                        </form>
                      <% else %>
                        <.button_artsy
                          variant="secondary"
                          size="sm"
                          phx-click="open_schedule_form"
                          phx-value-id={order.id}
                        >
                          {if order.pickup_scheduled_at,
                            do: "Reschedule Pick-up",
                            else: "Schedule Pick-up"}
                        </.button_artsy>
                        <button
                          :if={order.pickup_scheduled_at != nil}
                          phx-click="cancel_pickup"
                          phx-value-id={order.id}
                          class="btn btn-ghost btn-sm w-full text-warning"
                        >
                          Cancel Pick-up
                        </button>
                      <% end %>
                    </div>

                    <%!-- Add item to order (vendor) — e.g. buyer sees more work in person and wants it too --%>
                    <div :if={order.status in [:requested, :confirmed]}>
                      <%= if @add_item_order_id == order.id do %>
                        <div class="flex flex-col gap-2 bg-base-100 rounded-lg p-3">
                          <p class="text-xs font-semibold text-base-content/70">
                            Add an item to this order
                          </p>
                          <div class="flex flex-col gap-1 max-h-48 overflow-y-auto">
                            <button
                              :for={product <- @vendor_products}
                              :if={
                                !(product.unique_work &&
                                    Enum.any?(order.items, &(&1.product_id == product.id)))
                              }
                              type="button"
                              phx-click="vendor_add_item"
                              phx-value-order-id={order.id}
                              phx-value-product-id={product.id}
                              class="flex items-center gap-2 text-left px-2 py-1.5 rounded-lg hover:bg-base-200 w-full"
                            >
                              <div class="w-8 h-8 rounded overflow-hidden bg-base-300 shrink-0 flex items-center justify-center">
                                <img
                                  :if={thumb_url = Images.first_url(product.product_images, :thumb)}
                                  src={thumb_url}
                                  class="w-full h-full object-cover"
                                />
                              </div>
                              <span class="flex-1 truncate text-xs text-base-content">
                                {product.title}
                              </span>
                              <span class="text-xs text-base-content/60 shrink-0">
                                CA${Decimal.to_string(product.price)}
                              </span>
                            </button>
                            <p
                              :if={@vendor_products == []}
                              class="text-xs text-base-content/50 px-2 py-1"
                            >
                              You have no works for sale to add.
                            </p>
                          </div>
                          <button
                            type="button"
                            phx-click="cancel_add_item"
                            class="btn btn-ghost btn-sm"
                          >
                            Cancel
                          </button>
                        </div>
                      <% else %>
                        <.button_artsy
                          variant="secondary"
                          size="sm"
                          phx-click="open_add_item_form"
                          phx-value-id={order.id}
                        >
                          + Add Item
                        </.button_artsy>
                      <% end %>
                    </div>

                    <.button_artsy
                      :if={order.status in [:requested, :confirmed]}
                      variant="ghost"
                      size="sm"
                      phx-click="cancel_order"
                      phx-value-id={order.id}
                    >
                      Cancel Order
                    </.button_artsy>
                  </div>

                  <%!-- Buyer actions --%>
                  <div
                    :if={@current_role == :buyer && order.status in [:requested, :confirmed]}
                    class="flex flex-col gap-2"
                  >
                    <button
                      :if={order.pickup_scheduled_at != nil}
                      phx-click="cancel_pickup"
                      phx-value-id={order.id}
                      class="btn btn-ghost btn-sm w-full text-warning"
                    >
                      Request New Time
                    </button>
                    <.button_artsy
                      variant="ghost"
                      size="sm"
                      phx-click="cancel_order"
                      phx-value-id={order.id}
                    >
                      Cancel Order
                    </.button_artsy>
                  </div>
                </div>
              <% end %>
            </div>
          </div>
        </div>
      </div>
    </Layouts.artsy_main>
    """
  end

  # def get_username(user_id) do
  #   case ArtsyNeighbor.Accounts.get_user(user_id) do
  #     nil -> "Unknown User"
  #     user ->
  #       username = if user.username != nil and user.username != "", do: user.username, else: user.email
  #   end
  # end

  # The form's fields always come as a map, and the message as text;
  # anything else (only a hand-made event) falls through to the
  # catch-all at the end.
  def handle_event("validate_msg", %{"conversation_event" => params}, socket)
      when is_map(params) do
    changeset =
      %ConversationEvent{}
      |> ConversationEvent.message_changeset(form_fields(params))
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, :form, to_form(changeset))}
  end

  #
  # Limited per sender (RateLimit, :message). A message is counted
  # before it's saved, so several sent at the same moment (from several
  # pages) can't all slip past the limit; but only once it passes the
  # form's checks, so an empty one doesn't count. A refused message stays
  # in the box (the box is only emptied after a message is sent).
  def handle_event("post_msg", %{"conversation_event" => %{"body" => body}}, socket)
      when is_binary(body) do
    sender = socket.assigns.current_scope.user

    if message_body_ok?(body) do
      case RateLimit.check(:message, user: sender.id) do
        :ok ->
          send_message(socket, sender, body)

        {:error, {:rate_limited, ms_left}} ->
          {:noreply, put_flash(socket, :error, RateLimit.refusal_message(:message, ms_left))}
      end
    else
      # Not counted; saving it gives the form's error message.
      send_message(socket, sender, body)
    end
  end

  def handle_event("delete_message", %{"id" => id}, socket) do
    conversation = socket.assigns.conversation
    user_id = socket.assigns.current_scope.user.id

    with parsed_id when is_integer(parsed_id) <- parse_id(id),
         %ConversationEvent{conversation_id: conversation_id} = event <-
           Conversations.get_conv_event(parsed_id),
         true <- conversation_id == conversation.id,
         {:ok, updated_event} <- Conversations.soft_delete_event(event, user_id) do
      {:noreply, stream_insert(socket, :messages, updated_event)}
    else
      # The profile was removed while this page was open.
      {:error, :artist_removed} ->
        {:noreply,
         socket
         |> assign(:removed_vendor, true)
         |> assign(:can_report_buyer, false)
         |> put_flash(:error, removed_vendor_message())}

      _ ->
        {:noreply, put_flash(socket, :error, "Couldn't delete that message.")}
    end
  end

  # Adds the page of events just before the earliest one shown, at the
  # top of the list. The page keeps the earliest event itself (in
  # @earliest_shown), so the browser sends nothing to trust.
  # list_events_page/3 gives them oldest first; stream(..., at: 0) puts
  # each one at the top in turn, so they go in newest first to end up
  # in the right order.
  def handle_event("show_earlier_messages", _params, socket) do
    if socket.assigns.more_earlier do
      {events, more_earlier} =
        Conversations.list_events_page(
          socket.assigns.conversation.id,
          socket.assigns.earliest_shown
        )

      # No events can only mean the earlier ones were deleted from the
      # database meanwhile: keep the earliest one shown as it was (nil
      # would mean "the newest page" and show those again).
      earliest_shown =
        case events do
          [] -> socket.assigns.earliest_shown
          [earliest | _] -> earliest
        end

      {:noreply,
       socket
       |> stream(:messages, Enum.reverse(events), at: 0)
       |> assign(:earliest_shown, earliest_shown)
       |> assign(:more_earlier, more_earlier)}
    else
      {:noreply, socket}
    end
  end

  # ---------------------------------------------------------------------------
  # Order buttons
  #
  # Every order button sends the order's id from the browser, and anyone
  # can send these events by hand, with any id. So no handler trusts the
  # id: each one looks the order up again with open_order_from_event/2,
  # which only finds a still-open order of *this* conversation. The
  # vendor-only buttons (confirm, schedule pick-up, add item) also check
  # vendor?/1 first, because hiding a button in the template doesn't stop
  # its event from being sent.
  #
  # The Orders functions check who is acting again themselves, from the
  # current_scope passed to them, so these page checks are a second line
  # of defence, and the ones that decide which forms the page shows.
  # ---------------------------------------------------------------------------

  def handle_event("open_schedule_form", %{"id" => id}, socket) do
    with true <- vendor?(socket),
         %Order{status: :confirmed} = order <- open_order_from_event(socket, id) do
      {:noreply, assign(socket, :schedule_pickup_order_id, order.id)}
    else
      _ -> {:noreply, put_flash(socket, :error, "Could not open the pick-up form.")}
    end
  end

  def handle_event("cancel_schedule", _params, socket) do
    {:noreply, assign(socket, :schedule_pickup_order_id, nil)}
  end

  # The order id comes from the form's hidden field. (The
  # schedule_pickup_order_id assign only says which order's form is
  # showing.)
  def handle_event("submit_schedule", %{"schedule" => params}, socket) when is_map(params) do
    within_order_change_limit(socket, fn ->
      params = form_fields(params)

      with true <- vendor?(socket),
           %Order{status: :confirmed} = order <-
             open_order_from_event(socket, params["order_id"]) do
        schedule_pickup_from_form(socket, order, params)
      else
        _ -> {:noreply, put_flash(socket, :error, "Could not send schedule. Please try again.")}
      end
    end)
  end

  def handle_event("remove_order_item", %{"order-id" => order_id, "item-id" => item_id}, socket) do
    within_order_change_limit(socket, fn ->
      scope = socket.assigns.current_scope

      with %Order{} = order <- open_order_from_event(socket, order_id),
           parsed_item_id when is_integer(parsed_item_id) <- parse_id(item_id),
           {:ok, _} <- Orders.remove_order_item(scope, order, parsed_item_id) do
        {:noreply, reload_open_orders(socket)}
      else
        _ -> {:noreply, put_flash(socket, :error, "Could not remove item.")}
      end
    end)
  end

  def handle_event(
        "increment_order_item",
        %{"order-id" => order_id, "item-id" => item_id},
        socket
      ) do
    within_order_change_limit(socket, fn ->
      scope = socket.assigns.current_scope

      with %Order{} = order <- open_order_from_event(socket, order_id),
           parsed_item_id when is_integer(parsed_item_id) <- parse_id(item_id),
           {:ok, _} <- Orders.increment_order_item(scope, order, parsed_item_id) do
        {:noreply, reload_open_orders(socket)}
      else
        {:error, :unique_work} ->
          {:noreply,
           put_flash(socket, :error, "This is a one-of-a-kind work: there is only one.")}

        {:error, :not_available} ->
          {:noreply, put_flash(socket, :error, "This work is no longer for sale.")}

        {:error, :quantity_limit} ->
          {:noreply, put_flash(socket, :error, quantity_limit_message())}

        _ ->
          {:noreply, put_flash(socket, :error, "Could not update quantity.")}
      end
    end)
  end

  def handle_event("confirm_order", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope

    with true <- vendor?(socket),
         %Order{} = order <- open_order_from_event(socket, id),
         {:ok, confirmed_order} <- Orders.confirm_order(scope, order) do
      if confirmed_order.pickup_date do
        completion_url =
          url(
            ~p"/orders/#{confirmed_order.id}/complete-purchase/#{confirmed_order.complete_token}"
          )

        Orders.schedule_pickup(scope, confirmed_order, %{
          date: confirmed_order.pickup_date,
          time: confirmed_order.pickup_time,
          address: confirmed_order.pickup_address,
          instructions: confirmed_order.pickup_instructions || "",
          completion_url: completion_url
        })
      end

      {:noreply, reload_open_orders(socket)}
    else
      _ -> {:noreply, put_flash(socket, :error, "Could not confirm order.")}
    end
  end

  def handle_event("cancel_pickup", %{"id" => id}, socket) do
    within_order_change_limit(socket, fn ->
      scope = socket.assigns.current_scope

      with %Order{} = order <- open_order_from_event(socket, id),
           {:ok, _} <- Orders.cancel_pickup(scope, order) do
        {:noreply, reload_open_orders(socket)}
      else
        _ -> {:noreply, put_flash(socket, :error, "Could not cancel pick-up.")}
      end
    end)
  end

  def handle_event("cancel_order", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope

    with %Order{} = order <- open_order_from_event(socket, id),
         {:ok, _order} <- Orders.cancel_order(scope, order) do
      {:noreply, reload_open_orders(socket)}
    else
      _ -> {:noreply, put_flash(socket, :error, "Could not cancel order.")}
    end
  end

  # Lists only the vendor's works that are for sale: only those can go in
  # an order (Orders.add_item_to_order/3 refuses the rest). So a vendor
  # whose profile is paused (:inactive) has nothing to add until it's
  # active again. Decided 2026-11-23; commissions, later, will need their
  # own way in (NOTES.md).
  def handle_event("open_add_item_form", %{"id" => id}, socket) do
    with true <- vendor?(socket),
         %Order{} = order <- open_order_from_event(socket, id) do
      products = Products.list_available_products_by_artist(order.artist_id)

      {:noreply,
       socket
       |> assign(:add_item_order_id, order.id)
       |> assign(:vendor_products, products)}
    else
      _ -> {:noreply, put_flash(socket, :error, "Could not open the list of works.")}
    end
  end

  def handle_event("cancel_add_item", _params, socket) do
    {:noreply, assign(socket, :add_item_order_id, nil)}
  end

  # The product id comes from the browser too, so the product must be
  # one of this order's artist's own works: a vendor can't add another
  # artist's work to their order.
  def handle_event(
        "vendor_add_item",
        %{"order-id" => order_id, "product-id" => product_id},
        socket
      ) do
    within_order_change_limit(socket, fn ->
      scope = socket.assigns.current_scope

      with true <- vendor?(socket),
           %Order{} = order <- open_order_from_event(socket, order_id),
           %Product{} = product <- product_from_event(product_id),
           true <- product.artist_id == order.artist_id,
           {:ok, _} <- Orders.add_item_to_order(scope, order, product) do
        {:noreply,
         socket
         |> assign(:add_item_order_id, nil)
         |> reload_open_orders()}
      else
        {:error, :not_available} ->
          {:noreply, put_flash(socket, :error, "That work isn't for sale, so it can't be added.")}

        {:error, :quantity_limit} ->
          {:noreply, put_flash(socket, :error, quantity_limit_message())}

        _ ->
          {:noreply, put_flash(socket, :error, "Could not add item.")}
      end
    end)
  end

  # Catch-all, so it must stay the last handle_event clause. It gets any
  # event no clause above matched: an unknown name, or a known one with
  # its fields missing (e.g. "confirm_order" without an "id"). The page's
  # own buttons always send their fields, so only a hand-made event
  # lands here. Without this clause such an event would crash the page.
  # Logs only the event's name, not its fields, which may hold someone's
  # message text.
  def handle_event(event, _params, socket) do
    UnexpectedEvent.reply(socket, __MODULE__, event)
  end

  # The artist's profile was just removed, or their account suspended or
  # restored (Conversations.announce_artist_changed/1): read the
  # conversation again and show it at once, the buyer's warning or the
  # vendor's read-only notice.
  def handle_info({:artist_changed, _artist_id}, socket) do
    conversation =
      Conversations.get_conversation_with_participants(socket.assigns.conversation.id)

    role = socket.assigns.current_role

    {:noreply,
     socket
     |> assign(:conversation, conversation)
     |> assign(:removed_vendor, removed_vendor?(conversation, role))
     |> assign(:buyer_warning, buyer_warning(conversation, role))
     |> assign(:can_report_buyer, can_report_buyer?(conversation, role))}
  end

  def handle_info({:new_message, conv_event}, socket) do
    socket =
      if conv_event.event_type == :status_change do
        reload_open_orders(socket)
      else
        socket
      end

    # The buyer's first message (or first order) makes the buyer
    # reportable: show the link without a reload.
    socket =
      if socket.assigns.can_report_buyer do
        socket
      else
        assign(
          socket,
          :can_report_buyer,
          can_report_buyer?(socket.assigns.conversation, socket.assigns.current_role)
        )
      end

    {:noreply, stream_insert(socket, :messages, conv_event)}
  end

  # The vendor sees "Report a concern about this buyer" only when the
  # report page will open for them (Reviews.may_report_buyer?/2: an
  # order or a message from the buyer). An empty conversation, made by
  # a buyer who pressed "Message artist" and never wrote, has no link.
  # A vendor whose profile has been removed can't report (as
  # Reviews.may_report?/2 says), so no link for them either.
  defp can_report_buyer?(%{artist: %{status: :removed}}, :vendor), do: false

  defp can_report_buyer?(conversation, :vendor) do
    Reviews.may_report_buyer?(conversation.artist_id, conversation.buyer_id)
  end

  defp can_report_buyer?(_conversation, _role), do: false

  # True when the viewer is this conversation's artist and their profile
  # has been removed from the site (Artists.soft_delete_artist/1): they
  # can read the conversation but not write in it. The artist was loaded
  # with the conversation in handle_params/3; sending checks again
  # (Conversations.create_message_event/4 refuses), in case the profile
  # is removed while the page is open.
  defp removed_vendor?(conversation, :vendor) do
    conversation.artist.status == :removed
  end

  defp removed_vendor?(_conversation, _role), do: false

  defp removed_vendor_message do
    "Your artist profile has been removed from the site, so you can read " <>
      "this conversation but can't send or delete messages. If you think " <>
      "this is a mistake, please contact us."
  end

  # What the page warns the buyer about (see the template): nil, or the
  # reason the artist can't answer (Artists.warning_for_buyers/1). Only
  # the buyer is warned.
  defp buyer_warning(conversation, :buyer), do: Artists.warning_for_buyers(conversation.artist)
  defp buyer_warning(_conversation, _role), do: nil

  # True when the viewer is the artist of this conversation. current_role
  # is worked out on the server in handle_params/3, never taken from the
  # browser.
  defp vendor?(socket) do
    socket.assigns.current_role == :vendor
  end

  # Turns an order id sent by the browser into the order, but only if it
  # is a still-open order of the conversation on screen; nil otherwise
  # (a bad id, someone else's order, or one that was cancelled or
  # completed meanwhile). Looked up fresh, not taken from @open_orders,
  # so the buttons always act on the order's current state.
  defp open_order_from_event(socket, raw_order_id) do
    case parse_id(raw_order_id) do
      nil ->
        nil

      order_id ->
        Orders.get_open_order_in_conversation(socket.assigns.conversation.id, order_id)
    end
  end

  # Like open_order_from_event/2, for a product id: the product, any
  # status, or nil. The caller checks whose product it is.
  defp product_from_event(raw_product_id) do
    case parse_id(raw_product_id) do
      nil -> nil
      product_id -> Products.get_product_all_status(product_id)
    end
  end

  # The pick-up form's fields, checked and sent. Only called once
  # submit_schedule has checked the viewer is the vendor and the order is
  # a confirmed order of this conversation.
  defp schedule_pickup_from_form(socket, order, params) do
    artist = socket.assigns.current_scope.artist

    # Each field as text ("" if missing, or a list a hand-made event sent).
    date_raw = String.trim(parse_text(params["date"]) || "")
    time_raw = String.trim(parse_text(params["time"]) || "")
    address = String.trim(parse_text(params["address"]) || "")
    instructions = String.trim(parse_text(params["instructions"]) || "")
    save_default = params["save_default"] == "true"

    cond do
      address == "" ->
        {:noreply, put_flash(socket, :error, "Pick-up address is required.")}

      date_raw != "" and past_pickup_date?(date_raw) ->
        {:noreply, put_flash(socket, :error, "Pick-up date can't be in the past.")}

      true ->
        completion_url = url(~p"/orders/#{order.id}/complete-purchase/#{order.complete_token}")
        date = format_picked_date(date_raw)
        time = format_picked_time(time_raw)

        case Orders.schedule_pickup(socket.assigns.current_scope, order, %{
               date: date,
               time: time,
               address: address,
               instructions: instructions,
               completion_url: completion_url
             }) do
          {:ok, _event} ->
            socket = assign(socket, :schedule_pickup_order_id, nil)

            # Only once the pick-up is sent, so details the order refused
            # (too long) are never saved as the default either.
            if save_default do
              {:noreply, save_pickup_defaults(socket, artist, address, instructions)}
            else
              {:noreply, socket}
            end

          {:error, %Ecto.Changeset{} = changeset} ->
            {:noreply, put_flash(socket, :error, pickup_error_message(changeset))}

          {:error, _} ->
            {:noreply, put_flash(socket, :error, "Could not send schedule. Please try again.")}
        end
    end
  end

  # "Save as my default pickup info": the address and the instructions
  # become what the form is filled with next time.
  defp save_pickup_defaults(socket, artist, address, instructions) do
    result =
      Artists.update_pickup_defaults(artist, %{
        default_pickup_address: address,
        delivery_info: Map.put(artist.delivery_info || %{}, "pickup", instructions)
      })

    case result do
      {:ok, _artist} ->
        socket

      {:error, _changeset} ->
        put_flash(
          socket,
          :error,
          "The pick-up was sent, but it couldn't be saved as your default pick-up info."
        )
    end
  end

  # The pick-up form's boxes stop at their limit while typing (maxlength),
  # so this shows only for text that got past them. The only checks on
  # these fields are their lengths (Order.max_length/1).
  defp pickup_error_message(changeset) do
    starts = %{
      pickup_date: "The pick-up date is",
      pickup_time: "The pick-up time is",
      pickup_address: "The pick-up address is",
      pickup_instructions: "The instructions are"
    }

    too_long =
      Enum.find(changeset.errors, fn {field, _error} -> Map.has_key?(starts, field) end)

    case too_long do
      {field, _error} ->
        "#{starts[field]} too long: at most #{Order.max_length(field)} characters."

      nil ->
        "Could not send schedule. Please try again."
    end
  end

  defp quantity_limit_message do
    "An order can hold at most #{OrderItem.max_quantity()} of one work."
  end

  defp reload_open_orders(socket) do
    assign(
      socket,
      :open_orders,
      Orders.list_open_orders_for_conversation(socket.assigns.conversation.id)
    )
  end

  # Formats a message timestamp for display next to each bubble.
  # Shows time only (e.g. "2:34 PM") for messages sent today,
  # and date + time for older messages (e.g. "Apr 12, 2:34 PM").
  # Escapes the body text then wraps any http(s) URLs in clickable anchor tags.
  defp linkify(text) do
    escaped = Phoenix.HTML.html_escape(text) |> Phoenix.HTML.safe_to_string()

    linked =
      Regex.replace(~r/https?:\/\/[^\s]+/, escaped, fn url ->
        ~s(<a href="#{url}" target="_blank" class="underline text-primary break-all">#{url}</a>)
      end)

    Phoenix.HTML.raw(linked)
  end

  defp format_message_time(nil), do: ""

  defp format_message_time(dt) do
    timezone = Application.fetch_env!(:artsy_neighbor, :timezone)
    # Convert from UTC to local time before formatting.
    local = DateTime.shift_zone!(dt, timezone)
    today = DateTime.now!(timezone) |> DateTime.to_date()
    date = DateTime.to_date(local)

    if date == today do
      Calendar.strftime(local, "%I:%M %p")
    else
      Calendar.strftime(local, "%b %-d, %I:%M %p")
    end
  end

  # Today's date in the app's display timezone, as an ISO string — used as
  # the `min` attribute on the pick-up date input so past dates can't be picked.
  defp min_pickup_date do
    timezone = Application.fetch_env!(:artsy_neighbor, :timezone)
    DateTime.now!(timezone) |> DateTime.to_date() |> Date.to_iso8601()
  end

  defp past_pickup_date?(iso_date) do
    case Date.from_iso8601(iso_date) do
      {:ok, date} ->
        timezone = Application.fetch_env!(:artsy_neighbor, :timezone)
        today = DateTime.now!(timezone) |> DateTime.to_date()
        Date.compare(date, today) == :lt

      _ ->
        false
    end
  end

  # Formats the raw "YYYY-MM-DD" value from the date input into a human
  # string for storage/display, e.g. "June 5, 2026". Falls back to the raw
  # value if it somehow doesn't parse.
  defp format_picked_date(""), do: ""

  defp format_picked_date(iso_date) do
    case Date.from_iso8601(iso_date) do
      {:ok, date} -> Calendar.strftime(date, "%B %-d, %Y")
      _ -> iso_date
    end
  end

  # Formats the raw "HH:MM" value from the time input into a human string,
  # e.g. "2:00 PM". Falls back to the raw value if it doesn't parse.
  defp format_picked_time(""), do: ""

  defp format_picked_time(hh_mm) do
    with [h, m | _] <- String.split(hh_mm, ":"),
         {hour, ""} <- Integer.parse(h),
         {minute, ""} <- Integer.parse(m),
         {:ok, time} <- Time.new(hour, minute, 0) do
      Calendar.strftime(time, "%-I:%M %p")
    else
      _ -> hh_mm
    end
  end

  # Prefills the schedule form's address field: this order's own previously
  # used address (rescheduling) takes precedence over the vendor's saved default.
  defp default_pickup_address(order, artist) do
    cond do
      order.pickup_address not in [nil, ""] -> order.pickup_address
      artist -> artist.default_pickup_address || ""
      true -> ""
    end
  end

  defp default_pickup_instructions(order, artist) do
    cond do
      order.pickup_instructions not in [nil, ""] -> order.pickup_instructions
      artist -> get_in(artist.delivery_info || %{}, ["pickup"]) || ""
      true -> ""
    end
  end

  # Whether the text passes the message's own checks (not empty, not
  # too long), so that saving it can only fail for reasons that aren't
  # the sender's (e.g. the artist's profile removed meanwhile).
  defp message_body_ok?(body) do
    changeset =
      ConversationEvent.message_changeset(%ConversationEvent{}, %{
        body: body,
        actor_type: :buyer,
        conversation_id: 0
      })

    changeset.valid?
  end

  defp send_message(socket, sender, body) do
    case Conversations.create_message_event(
           socket.assigns.conversation,
           sender.id,
           socket.assigns.current_role,
           body
         ) do
      {:ok, _event} ->
        msg_changeset =
          ConversationEvent.message_changeset(%ConversationEvent{event_type: :message}, %{})

        # A notice from an earlier refused message ("your message is
        # still in the box") would be wrong now.
        {:noreply,
         socket
         |> clear_flash(:error)
         |> assign(:form, to_form(msg_changeset))
         |> update(:message_key, fn key -> key + 1 end)}

      # The profile was removed while this page was open.
      {:error, :artist_removed} ->
        {:noreply,
         socket
         |> assign(:removed_vendor, true)
         |> assign(:can_report_buyer, false)
         |> put_flash(:error, removed_vendor_message())}

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset))}
    end
  end

  # Order changes that post to the conversation and can be repeated over
  # and over (a pick-up scheduled or cancelled, works added, removed or
  # their number changed) count towards the user's limit (RateLimit,
  # :order_change), so nobody can flood the other's conversation with
  # them. Runs `change` (a function giving the handler's reply) only
  # within the limit. Confirming or cancelling an order can happen only
  # once each, so they aren't counted.
  defp within_order_change_limit(socket, change) do
    case RateLimit.check(:order_change, user: socket.assigns.current_scope.user.id) do
      :ok ->
        change.()

      {:error, {:rate_limited, ms_left}} ->
        {:noreply, put_flash(socket, :error, RateLimit.refusal_message(:order_change, ms_left))}
    end
  end
end
