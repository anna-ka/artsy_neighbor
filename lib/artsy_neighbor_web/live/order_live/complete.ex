defmodule ArtsyNeighborWeb.OrderLive.Complete do
  use ArtsyNeighborWeb, :live_view

  alias ArtsyNeighbor.Orders
  alias ArtsyNeighbor.Images

  def mount(%{"id" => id, "token" => token} = _params, _session, socket) do
    order = Orders.get_order!(id)
    buyer = socket.assigns.current_scope.user

    cond do
      order.buyer_id != buyer.id ->
        {:ok,
         socket
         |> put_flash(:error, "You are not authorised to complete this order.")
         |> push_navigate(to: ~p"/messages")}

      order.status != :confirmed ->
        {:ok,
         socket
         |> put_flash(:error, "This order is not waiting for pickup (status: #{order.status}).")
         |> push_navigate(to: ~p"/messages/#{order.conversation_id}")}

      true ->
        {:ok,
         socket
         |> assign(:order, order)
         |> assign(:token, token)
         |> assign(:page_title, "Complete Pickup")}
    end
  end

  # Both buttons act on the order as it is *now*, not as it was when the
  # page opened: the vendor may have cancelled it (or the buyer completed
  # it in another tab) meanwhile. Orders reads it again under a lock and
  # then refuses with :wrong_state. Only after such a refusal does the
  # page read the order again, for the status in the message: read any
  # earlier, it could miss a change made at that very moment.
  def handle_event("cancel_order", _params, socket) do
    order = socket.assigns.order

    case Orders.cancel_order(socket.assigns.current_scope, order) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:info, "Order cancelled.")
         |> push_navigate(to: ~p"/messages/#{order.conversation_id}")}

      {:error, :wrong_state} ->
        {:noreply, no_longer_open(socket, order.id)}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not cancel the order. Please try again.")}
    end
  end

  # The page doesn't update by itself when the vendor adds or removes an
  # item, so what is on screen is @order, from when the page opened (or
  # was last reloaded below). Orders completes only if the order still
  # holds the same works, quantities, prices and total (audit C-7);
  # otherwise the page shows the order as it is now and the buyer checks
  # it and presses again.
  def handle_event("complete_pickup", _params, socket) do
    order_seen = socket.assigns.order
    token = socket.assigns.token

    case Orders.complete_pickup(socket.assigns.current_scope, order_seen, token) do
      {:ok, _order} ->
        {:noreply,
         socket
         |> put_flash(:info, "Pickup complete — thank you!")
         |> push_navigate(to: ~p"/messages/#{order_seen.conversation_id}")}

      {:error, :order_changed} ->
        {:noreply,
         socket
         |> assign(:order, Orders.get_order!(order_seen.id))
         |> put_flash(
           :error,
           "The order has changed since this page opened. Please check the items and the new total, then press the button again."
         )}

      {:error, :invalid_token} ->
        {:noreply, put_flash(socket, :error, "This pickup link is invalid.")}

      {:error, :wrong_state} ->
        {:noreply, no_longer_open(socket, order_seen.id)}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Something went wrong. Please try again.")}
    end
  end

  # The order was cancelled or completed since the page opened: back to
  # the conversation, where its current state shows. Read again here,
  # after Orders refused, so the status in the message is the one that
  # made it refuse.
  defp no_longer_open(socket, order_id) do
    order = Orders.get_order!(order_id)

    socket
    |> put_flash(:error, "This order has changed (status: #{order.status}). Nothing was done.")
    |> push_navigate(to: ~p"/messages/#{order.conversation_id}")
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
      <div class="max-w-lg mx-auto px-4 py-12">
        <div class="bg-base-200 rounded-xl p-6 flex flex-col gap-6">
          <div>
            <h1 class="text-2xl font-bold text-base-content mb-1">Complete Purchase</h1>
            <p class="text-sm text-base-content/60">
              Confirm that you have received the following items from <span class="font-medium">{@order.artist_name}</span>.
            </p>
          </div>

          <%!-- Order items --%>
          <ul class="flex flex-col gap-3">
            <%= for item <- @order.items do %>
              <li class="flex items-center gap-3">
                <div class="w-14 h-14 rounded-lg overflow-hidden bg-base-300 shrink-0">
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
                <div class="flex-1">
                  <p class="text-sm font-medium text-base-content">{item.product_title}</p>
                  <p class="text-xs text-base-content/60">
                    CA${Decimal.to_string(item.unit_price)} each
                  </p>
                </div>
                <span :if={item.quantity > 1} class="text-sm text-base-content/60">
                  ×{item.quantity}
                </span>
              </li>
            <% end %>
          </ul>

          <%!-- Total --%>
          <div class="flex justify-between items-center border-t border-base-content/10 pt-4">
            <span class="text-sm text-base-content/60">Total price </span>
            <span class="text-lg font-bold text-base-content">
              CA${Decimal.to_string(@order.total)}
            </span>
          </div>

          <%!-- Confirm button --%>
          <button
            phx-click="complete_pickup"
            phx-disable-with="Completing…"
            class="btn btn-primary w-full"
          >
            Complete purchase — CA${Decimal.to_string(@order.total)}
          </button>

          <p class="text-xs text-center text-base-content/40">
            Only click once you have physically received your items.
          </p>

          <div class="border-t border-base-content/10 pt-4">
            <button
              phx-click="cancel_order"
              data-confirm="Cancel this order?"
              data-confirm-yes="Yes, cancel it"
              class="btn btn-ghost btn-sm w-full text-error"
            >
              Cancel order
            </button>
          </div>
        </div>
      </div>
    </Layouts.artsy_main>
    """
  end
end
