defmodule ArtsyNeighborWeb.ProductLive.Show do
  @moduledoc """
  A work's public page, `/products/:id`: the whole work (never cropped)
  with its other photos on the left, and its details, price and the
  "Request to buy" / "Send message" buttons on the right. Clicking the
  photo opens a large view of it. Below them: "More by <artist>" and
  "You may also like" (works by others in the same category), four
  works each.

  Only works that are for sale (see `Products.only_available/1`) have a
  page; any other address goes back to `/products` with "Product not
  found".

  The one exception is the owner's preview: the artist who made the
  work can open `/products/:id?preview=1` whatever its status (e.g. a
  draft), to see the page as buyers will. Same idea as the artist
  page's `?preview=1`. Their own Buy and Message buttons are disabled
  as always (see `own_work?/2`).
  """
  use ArtsyNeighborWeb, :live_view

  alias ArtsyNeighbor.Products
  alias ArtsyNeighbor.Images
  alias ArtsyNeighbor.Conversations
  alias ArtsyNeighbor.Orders
  alias ArtsyNeighbor.Orders.OrderItem
  alias ArtsyNeighbor.RateLimit
  alias ArtsyNeighbor.Reviews
  alias ArtsyNeighborWeb.Params

  import ArtsyNeighborWeb.CustomComponents,
    only: [
      artwork_card: 1,
      section_heading: 1,
      report_link: 1,
      area_label: 1,
      artwork_size: 1,
      exact_price: 1,
      delivery_options: 1,
      paragraphs: 1,
      star_rating: 1,
      review: 1,
      quiet_link: 1,
      carousel_loading: 2
    ]

  # How many works "More by <artist>" and "You may also like" show.
  @works_per_row 4

  def mount(_params, _session, socket) do
    {:ok, assign(socket, return_to: nil, return_label: nil, photo_index: 0)}
  end

  def handle_params(%{"id" => id} = params, _uri, socket) do
    case find_product(id, params, socket) do
      nil ->
        {:noreply,
         socket
         |> put_flash(:error, "Product not found.")
         |> push_navigate(to: ~p"/products")}

      {product, audience} ->
        images = Products.list_images_for_product(product.id)
        # The "Back to ..." link: only a page on this site, with one of
        # our own labels (see Params.parse_back_link/1).
        {return_to, return_label} = Params.parse_back_link(params)

        socket =
          socket
          |> maybe_flash_preview(audience)
          |> assign(return_to: return_to, return_label: return_label)
          |> assign(:product, product)
          |> assign(:own_work, own_work?(product, socket))
          |> assign(:images, images)
          |> assign(:reviews, Reviews.list_product_reviews_for_product(product.id))
          |> assign(:review_summary, Reviews.product_review_summary(product.id))
          |> assign(:photo_index, 0)
          |> assign(:page_title, product.title)
          |> assign(:more_by_artist, Products.list_more_by_artist(product, @works_per_row))
          |> assign(:similar_works, Products.list_similar_works(product, @works_per_row))

        {:noreply, socket}
    end
  end

  # Returns {product, :public} for a work for sale, {product, :owner_preview}
  # when its own artist previews it with ?preview=1 (any status), or nil.
  defp find_product(id, params, socket) do
    case Products.get_product_with_associations(id) do
      nil ->
        find_for_owner_preview(id, params, socket)

      product ->
        {product, :public}
    end
  end

  defp find_for_owner_preview(id, params, socket) do
    scope = socket.assigns.current_scope

    # Each step must match, or it's "Product not found" as for anyone
    # else: asked for a preview, logged in as an artist, the product
    # exists, and it's theirs.
    with "1" <- Map.get(params, "preview"),
         %{} = viewer_artist <- scope && scope.artist,
         %{} = product <- Products.get_product_with_associations_all_status(id),
         true <- product.artist_id == viewer_artist.id do
      {product, :owner_preview}
    else
      _ -> nil
    end
  end

  defp maybe_flash_preview(socket, :owner_preview) do
    put_flash(socket, :info, "Preview — buyers can't see this work yet.")
  end

  defp maybe_flash_preview(socket, :public), do: socket

  # True when the logged-in vendor is looking at one of their own works.
  # They can't buy from or message themselves, so both buttons are
  # shown to them but disabled.
  defp own_work?(product, socket) do
    scope = socket.assigns.current_scope
    viewer_artist = scope && scope.artist

    viewer_artist != nil && viewer_artist.id == product.artist_id
  end

  # An arrow on the photo or a thumbnail was pressed. The index wraps
  # around, so "next" on the last photo shows the first one.
  def handle_event("show_photo", %{"index" => index}, socket) do
    photo_count = length(socket.assigns.images)

    # The index comes from the browser and may be forged (not a number,
    # or a number sent as a number): that shows the first photo.
    photo_index =
      case Params.parse_integer(index) do
        number when is_integer(number) and photo_count > 0 -> Integer.mod(number, photo_count)
        _ -> 0
      end

    {:noreply, assign(socket, :photo_index, photo_index)}
  end

  # "Send message" and "Request to buy": the artist's own buttons are
  # disabled; these guard against a click that gets through anyway.
  def handle_event("message_artist", _params, %{assigns: %{own_work: true}} = socket) do
    {:noreply, socket}
  end

  def handle_event("request_to_buy", _params, %{assigns: %{own_work: true}} = socket) do
    {:noreply, socket}
  end

  # A logged-out visitor (current_scope nil) doesn't get these buttons,
  # but a hand-made event would otherwise crash the page on the missing
  # user.
  def handle_event(event, _params, %{assigns: %{current_scope: nil}} = socket)
      when event in ["message_artist", "request_to_buy"] do
    {:noreply, put_flash(socket, :error, "Please log in first.")}
  end

  # "Send message": finds or creates a conversation between the current
  # user (buyer) and the artist (seller), then opens it. A new one
  # counts towards the buyer's limit (RateLimit, :new_conversation).
  def handle_event("message_artist", _params, socket) do
    artist_id = socket.assigns.product.artist_id
    buyer_id = socket.assigns.current_scope.user.id

    case Conversations.open_conversation_with_artist(buyer_id, artist_id) do
      {:ok, conversation} ->
        {:noreply, push_navigate(socket, to: ~p"/messages/#{conversation.id}")}

      {:error, {:rate_limited, ms_left}} ->
        {:noreply,
         put_flash(socket, :error, RateLimit.refusal_message(:new_conversation, ms_left))}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, "Something went wrong. Please try again.")}
    end
  end

  # "Request to buy": adds the work to the buyer's open order with this
  # artist (starting one if there is none), then opens the conversation,
  # where the two of them arrange the rest.
  # Orders refuses a one-of-a-kind work that is already in the order
  # ({:error, :unique_work}), a work the order already holds
  # OrderItem.max_quantity/0 of ({:error, :quantity_limit}), and a new
  # order with an artist profile no user owns ({:error, :no_owner}).
  #
  # First it checks that the work can be ordered at all
  # (Orders.check_orderable/1), then opens the conversation: a new one
  # counts towards the buyer's limit (RateLimit, :new_conversation), and
  # nothing is ordered when that's refused. So a click that can't lead
  # to an order leaves no empty conversation and uses up nothing.
  def handle_event("request_to_buy", _params, socket) do
    product = socket.assigns.product
    scope = socket.assigns.current_scope

    with :ok <- Orders.check_orderable(product),
         {:ok, conversation} <-
           Conversations.open_conversation_with_artist(scope.user.id, product.artist_id) do
      request_to_buy(socket, scope, conversation, product)
    else
      {:error, {:rate_limited, ms_left}} ->
        {:noreply,
         put_flash(socket, :error, RateLimit.refusal_message(:new_conversation, ms_left))}

      {:error, reason} ->
        order_refused(socket, reason)
    end
  end

  defp request_to_buy(socket, scope, conversation, product) do
    result =
      case Orders.get_open_order_for_conversation(conversation.id) do
        nil ->
          Orders.create_order(scope, conversation, [%{product: product, quantity: 1}])

        order ->
          add_or_start_order(scope, conversation, order, product)
      end

    case result do
      {:ok, _} ->
        {:noreply, push_navigate(socket, to: ~p"/messages/#{conversation.id}")}

      {:error, reason} ->
        order_refused(socket, reason)
    end
  end

  # What the buyer is told when the work can't be ordered.
  defp order_refused(socket, reason) do
    case reason do
      :unique_work ->
        {:noreply,
         put_flash(socket, :error, "This is a unique work and it is already in your order.")}

      :not_available ->
        {:noreply, put_flash(socket, :error, "Sorry, this work is no longer for sale.")}

      :no_owner ->
        {:noreply,
         put_flash(socket, :error, "Sorry, this artist can't take orders on the site yet.")}

      :quantity_limit ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "Your order already holds #{OrderItem.max_quantity()} of this work, the most one order can."
         )}

      _other ->
        {:noreply, put_flash(socket, :error, "Something went wrong. Please try again.")}
    end
  end

  # Adds the work to the buyer's open order. If that order stopped being
  # open between looking it up and adding to it (the vendor cancelled it
  # at that moment: :wrong_state, or it was deleted: :not_found), starts
  # a new order instead, as if there had been no open order.
  defp add_or_start_order(scope, conversation, order, product) do
    case Orders.add_item_to_order(scope, order, product) do
      {:error, reason} when reason in [:wrong_state, :not_found] ->
        Orders.create_order(scope, conversation, [%{product: product, quantity: 1}])

      result ->
        result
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
      top_space={false}
    >
      <%!-- "Back to ...", as on the artist page: only when the page was
           opened with return_to and return_label. --%>
      <.link :if={@return_to && @return_label} navigate={@return_to} class="back-under-menu">
        ← {@return_label}
      </.link>

      <%!-- Top: the work left, its details right (one column on phones) --%>
      <div class="product-top">
        <.work_photos product={@product} images={@images} photo_index={@photo_index} />

        <div class="product-info">
          <h1>{@product.title}</h1>
          <div class="product-by">
            by <.link navigate={~p"/artists/#{@product.artist}"}>{@product.artist.nickname}</.link>
          </div>
          <div class="artist-area">{area_label(@product.artist.area_code)}</div>

          <ul class="product-facts">
            <li :if={present?(@product.materials)}>{@product.materials}</li>
            <li :if={artwork_size(@product)}>{artwork_size(@product)}</li>
            <li :if={@product.unique_work} class="product-unique">
              <%!-- A four-pointed star, from the mockup --%>
              <svg
                width="16"
                height="16"
                viewBox="0 0 24 24"
                fill="none"
                stroke="currentColor"
                stroke-width="1.6"
                aria-hidden="true"
              >
                <path d="M12 3l2.2 6.3L21 12l-6.8 2.7L12 21l-2.2-6.3L3 12l6.8-2.7z" />
              </svg>
              Unique work — one of a kind
            </li>
          </ul>

          <%!-- With reviews: links down to them and opens the list.
               Without: says so, as plain text (a link would only lead
               down to "No reviews yet."). --%>
          <div :if={@review_summary.count == 0} class="product-rating product-no-reviews">
            No reviews of this work yet
          </div>
          <div :if={@review_summary.count > 0} class="product-rating">
            <.star_rating
              label="Reviews of this work"
              rating={@review_summary.average}
              count={@review_summary.count}
              href="#work-reviews"
              phx-click={open_reviews()}
            />
          </div>

          <div class="product-price">{exact_price(@product.price)}</div>

          <.buy_buttons current_scope={@current_scope} own_work={@own_work} />

          <.info_sections
            product={@product}
            reviews={@reviews}
            review_summary={@review_summary}
            current_scope={@current_scope}
          />
        </div>
      </div>

      <%!-- Below the top, each after a thin line: more by the same
           artist, then similar works by others. A section with no
           works is left out. --%>
      <%= if @more_by_artist != [] do %>
        <hr class="product-divider" />
        <section id="more-by-artist" class="product-more">
          <.section_heading>More by {@product.artist.nickname}</.section_heading>
          <div class="card-grid">
            <.artwork_card :for={work <- @more_by_artist} product={work} show_artist={false} />
          </div>
          <div class="product-see-all">
            <.link navigate={~p"/artists/#{@product.artist}/store"}>
              See all works by {@product.artist.nickname} ›
            </.link>
          </div>
        </section>
      <% end %>

      <%= if @similar_works != [] do %>
        <hr class="product-divider" />
        <section id="similar-works" class="product-more">
          <.section_heading>You may also like</.section_heading>
          <div class="card-grid">
            <.artwork_card :for={work <- @similar_works} product={work} />
          </div>
        </section>
      <% end %>

      <div class="product-report">
        <.report_link
          :if={@current_scope && @current_scope.user}
          subject="product"
          id={@product.id}
          return_to={~p"/products/#{@product.id}"}
          return_label="Product page"
        >
          Report a concern about this listing
        </.report_link>
      </div>
    </Layouts.artsy_main>
    """
  end

  # The work's photos, one at a time: the whole photo, never cropped.
  # With more than one photo: small see-through arrows on the photo's own
  # edges and square thumbnails under it. No photos: the placeholder
  # picture. Clicking the photo (or the small "enlarge" button in its
  # corner) opens the large view, <.work_viewer>.
  attr :product, :map, required: true
  attr :images, :list, required: true
  attr :photo_index, :integer, required: true

  defp work_photos(assigns) do
    assigns = assign(assigns, :photo_count, length(assigns.images))

    ~H"""
    <div class="work-photos">
      <div class="work-view">
        <%!-- The frame is exactly as big as the photo, so the arrows
             (placed inside it) sit on the photo's own edges. --%>
        <div
          class="work-frame"
          aria-roledescription="carousel"
          aria-label={"Photos of #{@product.title}"}
        >
          <img
            :if={@photo_count == 0}
            src={Images.placeholder(:product)}
            alt={"#{@product.title} (no photo yet)"}
          />
          <img
            :for={{image, index} <- Enum.with_index(@images)}
            src={Images.url(image.path, :medium)}
            alt={"#{@product.title}, photo #{index + 1} of #{@photo_count}"}
            hidden={index != @photo_index}
            loading={carousel_loading(index, @photo_index)}
            class="work-enlargeable"
            phx-click={open_viewer()}
          />

          <button
            :if={@photo_count > 0}
            type="button"
            class="work-enlarge"
            phx-click={open_viewer()}
            aria-label="See a larger photo"
            title="See a larger photo"
          >
            <.icon name="hero-arrows-pointing-out" class="size-4" />
          </button>

          <%= if @photo_count > 1 do %>
            <button
              type="button"
              class="carousel-arrow prev"
              phx-click="show_photo"
              phx-value-index={@photo_index - 1}
              aria-label="Previous photo"
            >
              ‹
            </button>
            <button
              type="button"
              class="carousel-arrow next"
              phx-click="show_photo"
              phx-value-index={@photo_index + 1}
              aria-label="Next photo"
            >
              ›
            </button>
          <% end %>
        </div>
      </div>

      <div :if={@photo_count > 1} class="work-thumbs">
        <button
          :for={{image, index} <- Enum.with_index(@images)}
          type="button"
          class={index == @photo_index && "current"}
          phx-click="show_photo"
          phx-value-index={index}
          aria-label={"Show photo #{index + 1}"}
          aria-pressed={to_string(index == @photo_index)}
        >
          <img src={Images.url(image.path, :thumb)} alt="" />
        </button>
      </div>

      <.work_viewer
        :if={@photo_count > 0}
        product={@product}
        images={@images}
        photo_index={@photo_index}
      />
    </div>
    """
  end

  # Opens the large view (the "show-modal" listener in app.js).
  defp open_viewer, do: JS.dispatch("show-modal", to: "#work-viewer")

  # The large view: the photo being shown, as large as the window allows,
  # over a dark background, with the same arrows (and the arrow keys:
  # the data-arrow-keys listener in app.js presses the arrow buttons),
  # "Photo 2 of 3", a close button and, in the photo's corner, a "back to
  # normal size" button (the counterpart of the "enlarge" one). Esc or a
  # click on the dark area also closes it. It is the browser's own <dialog>, opened with
  # showModal() from app.js; ignore_attributes keeps LiveView from
  # removing its "open" attribute (which the browser sets, not the
  # server) every time the page updates, which would close it.
  attr :product, :map, required: true
  attr :images, :list, required: true
  attr :photo_index, :integer, required: true

  defp work_viewer(assigns) do
    assigns =
      assign(assigns,
        photo_count: length(assigns.images),
        image: Enum.at(assigns.images, assigns.photo_index)
      )

    ~H"""
    <dialog
      id="work-viewer"
      class="work-viewer"
      aria-label={"Large view of #{@product.title}"}
      data-close-on-backdrop
      data-arrow-keys
      phx-mounted={JS.ignore_attributes(["open"])}
    >
      <%!-- The frame is exactly as big as the photo, so the "back to
           normal size" button sits in the photo's own corner, where the
           "enlarge" button was. --%>
      <div class="work-viewer-frame">
        <%!-- Two copies of the same photo, stacked:
             * underneath, the :medium size, which the page has already
               downloaded, so it shows at once and gives the frame its
               size (the "back to normal size" button stays put);
             * on top, the :large size, covering it exactly (same
               proportions) once it has arrived. loading="lazy": the
               dialog is on the page even while closed, and lazy images
               that aren't shown are only fetched once it opens, so the
               big file isn't downloaded on every visit.
             The large one has an empty alt and aria-hidden, so a screen
             reader describes the photo only once. --%>
        <img
          src={Images.url(@image.path, :medium)}
          alt={"#{@product.title}, photo #{@photo_index + 1} of #{@photo_count}"}
        />
        <img
          class="work-viewer-large"
          src={Images.url(@image.path, :large)}
          alt=""
          aria-hidden="true"
          loading="lazy"
        />
        <form method="dialog">
          <button
            type="submit"
            class="work-enlarge work-viewer-shrink"
            aria-label="Back to the normal size"
            title="Back to the normal size"
          >
            <.icon name="hero-arrows-pointing-in" class="size-4" />
          </button>
        </form>
      </div>

      <form method="dialog">
        <button type="submit" class="work-viewer-close" aria-label="Close the large view">
          <.icon name="hero-x-mark" class="size-6" />
        </button>
      </form>

      <%= if @photo_count > 1 do %>
        <button
          type="button"
          class="work-viewer-arrow prev"
          data-arrow="prev"
          phx-click="show_photo"
          phx-value-index={@photo_index - 1}
          aria-label="Previous photo"
        >
          ‹
        </button>
        <button
          type="button"
          class="work-viewer-arrow next"
          data-arrow="next"
          phx-click="show_photo"
          phx-value-index={@photo_index + 1}
          aria-label="Next photo"
        >
          ›
        </button>
        <p class="work-viewer-count">Photo {@photo_index + 1} of {@photo_count}</p>
      <% end %>
    </dialog>
    """
  end

  # Under the buttons, separated by thin lines and always open: About
  # this work, Details, Pickup and delivery (the artist's options, as on
  # the Shop tab), and Reviews of this work (always there, "No reviews
  # yet." when there are none). Any other section with nothing to say
  # is left out.
  attr :product, :map, required: true
  attr :reviews, :list, required: true, doc: "The work's visible reviews, newest first"
  attr :review_summary, :map, required: true, doc: "%{count: ..., average: ...}"
  attr :current_scope, :any, required: true

  defp info_sections(assigns) do
    ~H"""
    <div class="product-sections">
      <section :if={paragraphs(@product.descr) != []}>
        <h2>About this work</h2>
        <p :for={paragraph <- paragraphs(@product.descr)}>{paragraph}</p>
      </section>

      <section :if={paragraphs(@product.details) != []}>
        <h2>Details</h2>
        <p :for={paragraph <- paragraphs(@product.details)}>{paragraph}</p>
      </section>

      <section :if={@product.artist.delivery_options != []}>
        <h2>Pickup and delivery</h2>
        <.delivery_options artist={@product.artist} />
      </section>

      <%!-- Always there, as on the artist's Shop tab: that a work has
           no reviews yet is worth knowing too --%>
      <section id="work-reviews">
        <h2>Reviews of this work</h2>
        <p :if={@review_summary.count == 0} class="product-no-reviews">No reviews yet.</p>
        <%= if @review_summary.count > 0 do %>
          <.star_rating look="full" rating={@review_summary.average} count={@review_summary.count} />
          <.work_reviews reviews={@reviews} current_scope={@current_scope} product={@product} />
          <%!-- The star row near the price jumps down here; this goes
               back up (as after each section at the end of the Shop tab) --%>
          <div class="back-to-top"><.quiet_link href="#top">Back to top</.quiet_link></div>
        <% end %>
      </section>
    </div>
    """
  end

  # The work's reviews. One or two are simply shown. More are closed by
  # default: "See reviews ›" opens all of them, "Hide reviews ‹" closes
  # them again (the browser's own <details>, so it needs no server round
  # trip). The star row near the price opens it too. ignore_attributes
  # keeps LiveView from removing the "open" attribute (set by the
  # browser, not the server) every time the page updates, which would
  # close it.
  attr :reviews, :list, required: true
  attr :current_scope, :any, required: true
  attr :product, :map, required: true

  defp work_reviews(assigns) do
    ~H"""
    <.review_list
      :if={length(@reviews) <= 2}
      reviews={@reviews}
      current_scope={@current_scope}
      product={@product}
    />
    <details
      :if={length(@reviews) > 2}
      id="work-reviews-list"
      class="work-reviews"
      phx-mounted={JS.ignore_attributes(["open"])}
    >
      <summary>
        <span class="when-closed">See reviews ›</span>
        <span class="when-open">Hide reviews ‹</span>
      </summary>
      <.review_list reviews={@reviews} current_scope={@current_scope} product={@product} />
    </details>
    """
  end

  # The reviews themselves, each with "Report this review" for
  # logged-in visitors.
  attr :reviews, :list, required: true
  attr :current_scope, :any, required: true
  attr :product, :map, required: true

  defp review_list(assigns) do
    ~H"""
    <ul class="review-list">
      <.review
        :for={review <- @reviews}
        id={"review-#{review.id}"}
        stars={review.stars}
        name={review.reviewer.username}
        date={review.submitted_at}
        text={review.body}
      >
        <:report :if={@current_scope && @current_scope.user}>
          <.report_link
            subject="product_review_of"
            id={review.id}
            return_to={~p"/products/#{@product.id}"}
            return_label="Product page"
          >
            Report this review
          </.report_link>
        </:report>
      </.review>
    </ul>
    """
  end

  # The star row near the price: opens the reviews (when they are closed
  # behind "See reviews ›"); its link then scrolls down to them.
  defp open_reviews, do: JS.set_attribute({"open", ""}, to: "#work-reviews-list")

  # The two main buttons, of equal width. Logged out: "Log in to buy",
  # with a line about creating an account under it. The artist sees
  # both buttons on their own works, disabled.
  attr :current_scope, :any, required: true
  attr :own_work, :boolean, required: true

  defp buy_buttons(assigns) do
    ~H"""
    <%= if @current_scope && @current_scope.user do %>
      <div class="product-actions">
        <.button variant="main" phx-click="request_to_buy" disabled={@own_work}>
          Request to buy
        </.button>
        <.button phx-click="message_artist" disabled={@own_work}>
          Send message
        </.button>
      </div>
    <% else %>
      <div class="product-actions">
        <.button variant="main" navigate={~p"/users/log-in"}>Log in to buy</.button>
      </div>
      <p class="product-small-note">
        New here? <.link navigate={~p"/users/register"}>Create an account</.link>
        — it only takes a minute.
      </p>
    <% end %>
    """
  end

  defp present?(nil), do: false
  defp present?(text), do: String.trim(text) != ""
end
