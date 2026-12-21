defmodule ArtsyNeighborWeb.ReviewLive.OfProductsStep do
  # Step 2 of the buyer review flow: the buyer rates each product in the order
  # individually. This step is entirely optional — the buyer can skip every item
  # or submit reviews for only some of them.
  #
  # All per-product form state lives in @reviews, a map keyed by product_id:
  #   %{product_id => %{stars, body, submitted, editing, existing_review,
  #                     removed_by_admin, error}}
  # (removed_by_admin: an admin deleted this work's review, so it can't be
  # written again; the card says so instead of showing a form.)
  #
  # Each product card is independent: the buyer can submit or edit one without
  # touching the others, and submit calls update when an existing review is present.
  #
  # New reviews can be written while the order's review window is open;
  # existing ones can be changed while their own edit window is open, also
  # after the review window has closed (see "Windows" in Reviews). Then the
  # page opens only if there is such a review, and the cards of works without
  # a review say the window has closed instead of showing a form.
  use ArtsyNeighborWeb, :live_view

  alias ArtsyNeighborWeb.UnexpectedEvent

  alias ArtsyNeighbor.Orders
  alias ArtsyNeighbor.Images
  alias ArtsyNeighbor.Reviews
  alias ArtsyNeighborWeb.Params

  def mount(%{"id" => id}, _session, socket) do
    order = Orders.get_order!(Params.parse_id!(id))
    user = socket.assigns.current_scope.user
    days_left = Reviews.days_remaining_in_window(order)

    # Load full ProductReview structs (not just IDs) so we can pre-fill
    # the form and call update/2 on edit.
    existing_by_product =
      order.id
      |> Reviews.get_product_reviews_for_order()
      |> Map.new(fn r -> {r.product_id, r} end)

    cond do
      order.buyer_id != user.id ->
        {:ok,
         socket
         |> put_flash(:error, "You are not authorised to review this order.")
         |> push_navigate(to: ~p"/messages")}

      order.status != :completed ->
        {:ok,
         socket
         |> put_flash(:error, "This order is not complete yet.")
         |> push_navigate(to: ~p"/messages/#{order.conversation_id}")}

      days_left == 0 and not Reviews.any_product_review_editable?(order.id) ->
        {:ok,
         socket
         |> put_flash(:info, "The review window for this order has closed.")
         |> push_navigate(to: ~p"/messages/#{order.conversation_id}")}

      true ->
        # De-duplicate by product_id: if the buyer ordered qty 2 of the same
        # product, we still only show one review card for it.
        products =
          order.items
          |> Enum.filter(& &1.product_id)
          |> Enum.uniq_by(& &1.product_id)
          |> Enum.map(fn item ->
            %{
              id: item.product_id,
              title: item.product_title,
              thumb_url: Images.first_url(item.product && item.product.product_images, :thumb)
            }
          end)

        removed_by_admin = Reviews.product_ids_removed_by_admin(order.id)

        reviews =
          Map.new(products, fn p ->
            existing = Map.get(existing_by_product, p.id)

            {p.id,
             %{
               stars: existing && existing.stars,
               body: (existing && existing.body) || "",
               submitted: not is_nil(existing),
               editing: false,
               existing_review: existing,
               removed_by_admin: MapSet.member?(removed_by_admin, p.id),
               error: nil
             }}
          end)

        {:ok,
         socket
         |> assign(:order, order)
         |> assign(:days_left, days_left)
         |> assign(:products, products)
         |> assign(:reviews, reviews)
         |> assign(:confirming_leave, false)
         |> assign(:page_title, "Review your items")}
    end
  end

  # Star buttons use phx-value-product-id to identify which card they belong to,
  # so a single event handler can serve all cards on the page.
  #
  # The product id and the stars come from the browser, so they may be
  # forged: an id that isn't one of this order's products, or stars that
  # aren't 1 to 5, are ignored rather than crashing the page.
  def handle_event("set_stars", %{"product-id" => pid_str, "stars" => stars_str}, socket) do
    product_id = order_product_id(socket, pid_str)
    stars = Params.parse_stars(stars_str)

    if product_id && stars do
      reviews =
        Map.update!(socket.assigns.reviews, product_id, fn r ->
          %{r | stars: stars, error: nil}
        end)

      {:noreply, assign(socket, :reviews, reviews)}
    else
      {:noreply, socket}
    end
  end

  # Reveal the edit form for an already-submitted product card.
  def handle_event("edit_product", %{"product-id" => pid_str}, socket) do
    case order_product_id(socket, pid_str) do
      nil ->
        {:noreply, socket}

      product_id ->
        reviews =
          Map.update!(socket.assigns.reviews, product_id, fn r -> %{r | editing: true} end)

        {:noreply, assign(socket, :reviews, reviews)}
    end
  end

  # Each product form carries a hidden product_id field so this single handler
  # can route the body update to the right entry in @reviews.
  def handle_event("form_changed", %{"product_id" => pid_str} = params, socket) do
    case order_product_id(socket, pid_str) do
      nil ->
        {:noreply, socket}

      product_id ->
        # Anything but text (only a hand-made event can send that) keeps
        # the text as it was.
        body =
          Params.parse_text(params["body"]) || socket.assigns.reviews[product_id].body

        reviews =
          Map.update!(socket.assigns.reviews, product_id, fn r -> %{r | body: body} end)

        {:noreply, assign(socket, :reviews, reviews)}
    end
  end

  def handle_event("submit_product", %{"product_id" => pid_str} = params, socket) do
    case order_product_id(socket, pid_str) do
      nil -> {:noreply, socket}
      product_id -> submit_product(socket, product_id, params)
    end
  end

  # "Done — back to order". Asks first, every time, if
  #   - a card has stars or text that weren't submitted (only each
  #     card's own button saves; "Done" doesn't), so nothing typed is
  #     lost without a word; or
  #   - a work has no review yet and one can still be written: reviews
  #     of works are optional, but encouraged (her decision 2026-12-21).
  # Otherwise straight back to the order.
  #
  # The review window is worked out again first: the page may have been
  # open since before it closed, and then there is nothing left to ask
  # about works without a review.
  def handle_event("done", _params, socket) do
    socket = refresh_days_left(socket)

    if something_to_ask?(socket.assigns) do
      {:noreply, assign(socket, :confirming_leave, true)}
    else
      {:noreply, back_to_order(socket)}
    end
  end

  def handle_event("leave_without_saving", _params, socket) do
    {:noreply, back_to_order(socket)}
  end

  def handle_event("stay", _params, socket) do
    {:noreply, assign(socket, :confirming_leave, false)}
  end

  # Any other event, or one of the above with its fields missing (only a
  # hand-made event can be like that), is logged and ignored instead of
  # crashing the page. Logs only the event's name, not its fields, which
  # may hold review text.
  def handle_event(event, _params, socket) do
    UnexpectedEvent.reply(socket, __MODULE__, event)
  end

  # days_left as of now, from the order read again. Set once in mount;
  # a page left open may outlast the review window.
  defp refresh_days_left(socket) do
    order = Orders.get_order!(socket.assigns.order.id)

    socket
    |> assign(:order, order)
    |> assign(:days_left, Reviews.days_remaining_in_window(order))
  end

  defp back_to_order(socket) do
    push_navigate(socket, to: ~p"/orders/#{socket.assigns.order.id}")
  end

  defp something_to_ask?(assigns) do
    unsaved_titles(assigns.products, assigns.reviews) != [] or
      unreviewed_titles(assigns.products, assigns.reviews, assigns.days_left) != []
  end

  # The titles of the works that have no review yet and can still get
  # one: the review window is open (days_left above 0), and no admin
  # removed this work's review. A review the buyer deleted themselves
  # counts as none (it isn't loaded), so it may be written again.
  defp unreviewed_titles(products, reviews, days_left) do
    if days_left > 0 do
      products
      |> Enum.filter(fn product ->
        state = reviews[product.id]
        is_nil(state.existing_review) and not state.removed_by_admin
      end)
      |> Enum.map(fn product -> product.title end)
    else
      []
    end
  end

  # The titles of the works whose card has stars or text the buyer
  # hasn't submitted, in the page's order.
  defp unsaved_titles(products, reviews) do
    products
    |> Enum.filter(fn product -> unsaved?(reviews[product.id]) end)
    |> Enum.map(fn product -> product.title end)
  end

  # A card is unsaved when its form is showing and differs from what is
  # saved: for a new review, any stars or text; for a review being
  # edited, stars or text other than the saved ones.
  defp unsaved?(state) do
    form_showing = not state.submitted or state.editing

    case state.existing_review do
      nil ->
        form_showing and (not is_nil(state.stars) or String.trim(state.body) != "")

      saved ->
        form_showing and
          (state.stars != saved.stars or String.trim(state.body) != (saved.body || ""))
    end
  end

  # "Heron", "Heron and Kelp", "Heron, Kelp and Shells".
  defp join_titles([only]), do: only

  defp join_titles(titles) do
    {all_but_last, [last]} = Enum.split(titles, -1)
    Enum.join(all_but_last, ", ") <> " and " <> last
  end

  # The product id sent by the browser, as an integer, if it is one of
  # this order's products (the keys of @reviews); nil otherwise.
  defp order_product_id(socket, pid_str) do
    product_id = Params.parse_id(pid_str)

    if Map.has_key?(socket.assigns.reviews, product_id) do
      product_id
    else
      nil
    end
  end

  # Saves the review of one product (a new one, or changes to an existing
  # one) and updates its card.
  defp submit_product(socket, product_id, params) do
    order = socket.assigns.order
    scope = socket.assigns.current_scope
    state = socket.assigns.reviews[product_id]

    # The hidden <input name="stars"> in the form mirrors the assign, but the
    # assign is the source of truth. We fall back to the form param only in case
    # the assign was somehow lost (e.g. a reconnect between star-click and submit).
    # A missing or bad value there counts as no rating.
    stars = state.stars || Params.parse_stars(Map.get(params, "stars"))

    if is_nil(stars) do
      {:noreply, put_card_error(socket, product_id, "Please choose a star rating.")}
    else
      attrs = %{
        stars: stars,
        body: String.trim(Params.parse_text(params["body"]) || state.body)
      }

      # Reviews checks everything again (who, the order, the windows,
      # the work is in the order), from the database: the page may have
      # been open for a while, or opened after the review window for a
      # review that can still be changed.
      result =
        case state.existing_review do
          nil -> Reviews.create_product_review(scope, order, product_id, attrs)
          existing -> Reviews.update_product_review(scope, existing, attrs)
        end

      case result do
        # Mark this product as done and clear the edit flag.
        {:ok, saved_review} ->
          reviews =
            Map.update!(socket.assigns.reviews, product_id, fn r ->
              %{r | submitted: true, editing: false, existing_review: saved_review, error: nil}
            end)

          # A submitted card answers the question after "Done": it
          # closes, so it doesn't change under the buyer while they type
          # on another card. Pressing "Done" again asks again, about
          # what is left then.
          {:noreply,
           socket
           |> assign(:reviews, reviews)
           |> assign(:confirming_leave, false)}

        # Closed since the page opened: the cards of works without a
        # review then say so too (they follow days_left).
        {:error, :review_window_closed} ->
          {:noreply,
           socket
           |> refresh_days_left()
           |> put_card_error(product_id, "The review window for this order has closed.")}

        {:error, :edit_window_expired} ->
          {:noreply, put_card_error(socket, product_id, Reviews.edit_window_closed_message())}

        # Written meanwhile, e.g. in another tab.
        {:error, :already_reviewed} ->
          {:noreply, put_card_error(socket, product_id, Reviews.already_reviewed_message())}

        # An admin deleted it (since this page opened, or a hand-made
        # event); it can't be written again.
        {:error, :removed_by_admin} ->
          {:noreply, put_card_error(socket, product_id, Reviews.removed_by_admin_message())}

        {:error, %Ecto.Changeset{} = changeset} ->
          msg =
            Ecto.Changeset.traverse_errors(changeset, fn {m, _opts} -> m end)
            |> Enum.map_join(", ", fn {f, msgs} -> "#{f} #{Enum.join(msgs, ", ")}" end)

          {:noreply, put_card_error(socket, product_id, msg)}

        # Deleted meanwhile (another tab), or a refusal the checks in
        # mount make unlikely.
        {:error, _reason} ->
          {:noreply,
           put_card_error(
             socket,
             product_id,
             "Could not save the review. Please reload the page."
           )}
      end
    end
  end

  # Shows `message` on one product's card.
  defp put_card_error(socket, product_id, message) do
    reviews =
      Map.update!(socket.assigns.reviews, product_id, fn r -> %{r | error: message} end)

    assign(socket, :reviews, reviews)
  end

  defp star_label(n) do
    %{1 => "Poor", 2 => "Fair", 3 => "Good", 4 => "Very good", 5 => "Excellent"}[n]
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
      <div class="max-w-lg mx-auto px-4 py-12 flex flex-col gap-6">
        <div>
          <p class="text-xs text-base-content/50 uppercase tracking-widest mb-2">Step 2 of 2</p>
          <h1 class="text-2xl font-bold text-base-content">Review your items</h1>
          <p :if={@days_left > 0} class="text-sm text-base-content/60 mt-1">
            Rate each piece individually. You have {@days_left} day{if @days_left != 1, do: "s"} left.
            All fields are optional — skip any item you prefer not to review.
          </p>
          <p :if={@days_left == 0} class="text-sm text-base-content/60 mt-1">
            The time for new reviews has ended, but you can still change the reviews you wrote
            for {Reviews.edit_window_days()} days after writing them.
          </p>
        </div>

        <div :for={product <- @products} class="bg-base-200 rounded-xl p-5 flex flex-col gap-4">
          <% state = @reviews[product.id] %>

          <div class="flex items-center gap-3">
            <div class="w-12 h-12 rounded-lg overflow-hidden bg-base-300 shrink-0">
              <%= if product.thumb_url do %>
                <img
                  src={product.thumb_url}
                  alt={product.title}
                  class="w-full h-full object-cover"
                />
              <% else %>
                <div class="w-full h-full flex items-center justify-center text-base-content/20 text-xs">
                  ?
                </div>
              <% end %>
            </div>
            <div class="flex-1 min-w-0">
              <p class="text-sm font-medium text-base-content truncate">{product.title}</p>
              <p :if={state.submitted and not state.editing} class="text-xs text-success mt-0.5">
                Review submitted ✓
              </p>
            </div>
            <%!-- Edit button — only while the review's edit window is open --%>
            <button
              :if={
                (state.submitted and not state.editing and state.existing_review) &&
                  Reviews.within_edit_window?(state.existing_review)
              }
              phx-click="edit_product"
              phx-value-product-id={product.id}
              class="btn btn-xs btn-ghost shrink-0"
            >
              Edit
            </button>
          </div>

          <%= cond do %>
            <% state.submitted and not state.editing -> %>
              <p class="text-sm text-base-content/50 italic">
                {if state.stars, do: "#{state.stars} ★ — ", else: ""}Thank you for your review!
              </p>
            <% is_nil(state.existing_review) and state.removed_by_admin -> %>
              <p class="text-sm text-base-content/40 italic">
                {Reviews.removed_by_admin_message()}
              </p>
            <% is_nil(state.existing_review) and @days_left == 0 -> %>
              <p class="text-sm text-base-content/40 italic">
                The review window for this order has closed.
              </p>
            <% true -> %>
              <div>
                <p class="text-sm font-medium text-base-content mb-2">Rating</p>
                <div class="flex gap-1">
                  <button
                    :for={i <- 1..5}
                    type="button"
                    phx-click="set_stars"
                    phx-value-product-id={product.id}
                    phx-value-stars={i}
                    class={[
                      "text-3xl transition-colors select-none leading-none",
                      if((state.stars || 0) >= i,
                        do: "text-warning",
                        else: "text-base-content/20 hover:text-warning/50"
                      )
                    ]}
                  >
                    ★
                  </button>
                </div>
                <p :if={state.stars} class="text-xs text-base-content/50 mt-1">
                  {star_label(state.stars)}
                </p>
              </div>

              <form
                id={"product-review-form-#{product.id}"}
                phx-submit="submit_product"
                phx-change="form_changed"
                class="flex flex-col gap-3"
              >
                <input type="hidden" name="product_id" value={product.id} />
                <input type="hidden" name="stars" value={state.stars || ""} />
                <div>
                  <textarea
                    name="body"
                    rows="3"
                    maxlength="500"
                    class="textarea textarea-bordered w-full text-sm resize-none"
                    placeholder="Share your thoughts on this piece (optional)"
                  >{state.body}</textarea>
                  <p class="text-right text-xs text-base-content/40 mt-1">
                    {String.length(state.body)}/500
                  </p>
                </div>
                <p :if={state.error} class="text-sm text-error">{state.error}</p>
                <button type="submit" class="btn btn-primary btn-sm w-full">
                  {if state.existing_review, do: "Save changes", else: "Submit review for this item"}
                </button>
              </form>
          <% end %>
        </div>

        <% unsaved = unsaved_titles(@products, @reviews) %>
        <% unreviewed = unreviewed_titles(@products, @reviews, @days_left) %>
        <% asking = @confirming_leave and (unsaved != [] or unreviewed != []) %>
        <%!-- Asked after "Done". Unsaved stars or text come first, since
             something would be lost; otherwise a reminder of the works
             not reviewed yet. --%>
        <%!-- Both questions are pop-ups (DaisyUI's modal, drawn by the
             server), so they can't be missed below a long order.
             Clicking outside the box or pressing Escape counts as
             staying. --%>
        <div
          :if={asking}
          class="modal modal-open"
          phx-window-keydown="stay"
          phx-key="Escape"
        >
          <div
            :if={unsaved != []}
            id="unsaved-reviews-warning"
            class="modal-box max-w-md space-y-3"
            role="dialog"
            aria-modal="true"
            aria-labelledby="unsaved-reviews-title"
          >
            <p id="unsaved-reviews-title" class="font-semibold text-lg">
              You haven't submitted your review of {join_titles(unsaved)}.
            </p>
            <p>
              Leave anyway? What you wrote there will be lost.
            </p>
            <div class="modal-action flex-col gap-2 sm:flex-row">
              <button phx-click="stay" class="btn btn-primary w-full sm:w-auto">
                Stay and submit
              </button>
              <button phx-click="leave_without_saving" class="btn btn-ghost w-full sm:w-auto">
                Leave without saving
              </button>
            </div>
          </div>

          <div
            :if={unsaved == []}
            id="unreviewed-works-reminder"
            class="modal-box max-w-md space-y-3"
            role="dialog"
            aria-modal="true"
            aria-labelledby="unreviewed-works-title"
          >
            <p id="unreviewed-works-title" class="font-semibold text-lg">
              You haven't reviewed {join_titles(unreviewed)} yet.
            </p>
            <p>
              Reviews are optional, but they help other buyers and the artist.
            </p>
            <div class="modal-action flex-col gap-2 sm:flex-row">
              <button phx-click="stay" class="btn btn-primary w-full sm:w-auto">
                {if length(unreviewed) == 1, do: "Review it now", else: "Review them now"}
              </button>
              <button phx-click="leave_without_saving" class="btn btn-ghost w-full sm:w-auto">
                {if length(unreviewed) == 1, do: "Skip it for now", else: "Skip them for now"}
              </button>
            </div>
          </div>
          <div class="modal-backdrop" phx-click="stay"></div>
        </div>

        <button
          :if={not asking}
          phx-click="done"
          class="btn btn-ghost w-full"
        >
          Done — back to order
        </button>
      </div>
    </Layouts.artsy_main>
    """
  end
end
