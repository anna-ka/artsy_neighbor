defmodule ArtsyNeighborWeb.AdminProductLive.Show do
  use ArtsyNeighborWeb, :live_view

  alias ArtsyNeighbor.Products
  alias ArtsyNeighbor.Images
  alias ArtsyNeighborWeb.Params
  import ArtsyNeighborWeb.CustomComponents, only: [button_artsy: 1]

  require Logger

  @impl true
  def mount(_params, _session, socket) do
    {:ok, socket}
  end

  @impl true
  def handle_params(%{"id" => id}, _uri, socket) do
    # A bad id in the address (not a number, or too big for the
    # database) counts as "not found" too.
    product_id = Params.parse_id(id)
    product = product_id && Products.get_product_with_associations_all_status(product_id)

    case product do
      nil ->
        {:noreply,
         socket
         |> put_flash(:error, "Product not found.")
         |> push_navigate(to: ~p"/admin/products")}

      product ->
        images = Products.list_images_for_product(product.id)

        socket =
          socket
          |> assign(:product, product)
          |> assign(:images, images)
          |> assign(:current_image_index, 0)
          |> assign(:page_title, product.title)

        {:noreply, socket}
    end
  end

  @impl true
  # The photo arrows and thumbnails. The index wraps around, so "next"
  # on the last photo shows the first one. With no photos (the buttons
  # aren't shown then, but an event can be forged) it stays at 0.
  def handle_event("prev_image", _, socket) do
    {:noreply, show_image(socket, socket.assigns.current_image_index - 1)}
  end

  def handle_event("next_image", _, socket) do
    {:noreply, show_image(socket, socket.assigns.current_image_index + 1)}
  end

  # The index comes from the browser and may be forged; anything that
  # isn't a whole number shows the first photo.
  def handle_event("select_image", %{"index" => index}, socket) do
    case Params.parse_integer(index) do
      nil -> {:noreply, show_image(socket, 0)}
      number -> {:noreply, show_image(socket, number)}
    end
  end

  # Any other event, or one of the above with its fields missing (only a
  # hand-made event can be like that), is logged and ignored instead of
  # crashing the page.
  def handle_event(event, _params, socket) do
    Logger.warning("AdminProductLive.Show: unexpected event #{inspect(event)}")

    {:noreply, put_flash(socket, :error, "Something went wrong. Please reload the page.")}
  end

  defp show_image(socket, index) do
    photo_count = length(socket.assigns.images)

    if photo_count > 0 do
      assign(socket, :current_image_index, Integer.mod(index, photo_count))
    else
      assign(socket, :current_image_index, 0)
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.artsy_main
      flash={@flash}
      variant="admin"
      nav_categories={@nav_categories}
      current_scope={@current_scope}
      has_unread={@has_unread_messages}
      pending_reviews_as_buyer={@pending_reviews_as_buyer}
      pending_reviews_as_vendor={@pending_reviews_as_vendor}
    >
      <div class="max-w-7xl mx-auto px-4 py-8 bg-base-100">
        <%!-- Admin Actions Header --%>
        <.header>
          {@product.title}
          <:actions>
            <.button_artsy navigate={~p"/admin/products"} variant="ghost">
              <.icon name="hero-arrow-left" /> Back
            </.button_artsy>
            <.button_artsy
              navigate={~p"/admin/products/#{@product}/edit?return_to=show"}
              variant="primary"
            >
              <.icon name="hero-pencil-square" /> Edit
            </.button_artsy>
          </:actions>
        </.header>

        <%!-- Main Section: Two Columns --%>
        <div class="grid grid-cols-1 lg:grid-cols-2 gap-8 mb-12 items-start mt-8">
          <%!-- Left Column: Image Gallery --%>
          <div>
            <%!-- Main Image --%>
            <div class="relative aspect-square w-full rounded-lg overflow-hidden bg-base-300 flex items-center justify-center mb-4 group">
              <img
                src={main_image_url(@images, @current_image_index)}
                alt={@product.title}
                class="w-full h-full object-contain"
              />

              <%!-- Left Arrow --%>
              <button
                :if={length(@images) > 1}
                phx-click="prev_image"
                class="absolute left-2 top-1/2 -translate-y-1/2 bg-base-100/80 hover:bg-base-100 text-base-content rounded-full p-2 opacity-0 group-hover:opacity-100 transition-opacity"
              >
                <svg
                  xmlns="http://www.w3.org/2000/svg"
                  class="h-6 w-6"
                  fill="none"
                  viewBox="0 0 24 24"
                  stroke="currentColor"
                >
                  <path
                    stroke-linecap="round"
                    stroke-linejoin="round"
                    stroke-width="2"
                    d="M15 19l-7-7 7-7"
                  />
                </svg>
              </button>

              <%!-- Right Arrow --%>
              <button
                :if={length(@images) > 1}
                phx-click="next_image"
                class="absolute right-2 top-1/2 -translate-y-1/2 bg-base-100/80 hover:bg-base-100 text-base-content rounded-full p-2 opacity-0 group-hover:opacity-100 transition-opacity"
              >
                <svg
                  xmlns="http://www.w3.org/2000/svg"
                  class="h-6 w-6"
                  fill="none"
                  viewBox="0 0 24 24"
                  stroke="currentColor"
                >
                  <path
                    stroke-linecap="round"
                    stroke-linejoin="round"
                    stroke-width="2"
                    d="M9 5l7 7-7 7"
                  />
                </svg>
              </button>
            </div>

            <%!-- Thumbnail Gallery --%>
            <div class="grid grid-cols-4 gap-2">
              <%= for {image, idx} <- Enum.with_index(@images) do %>
                <div
                  phx-click="select_image"
                  phx-value-index={idx}
                  class={[
                    "aspect-square rounded-lg overflow-hidden bg-base-100 cursor-pointer hover:opacity-75 transition-opacity border-2 flex items-center justify-center",
                    if(idx == @current_image_index,
                      do: "border-primary",
                      else: "border-transparent hover:border-primary"
                    )
                  ]}
                >
                  <img
                    src={Images.url(image.path, :thumb)}
                    alt={"#{@product.title} - thumbnail #{idx + 1}"}
                    class="w-full h-full object-contain"
                  />
                </div>
              <% end %>
            </div>
          </div>

          <%!-- Right Column: Product Information --%>
          <div>
            <%!-- Title, Artist, Category --%>
            <div class="mb-5">
              <h1 class="text-4xl font-bold mb-2 text-base-content">{@product.title}</h1>
              <p class="text-xl text-base-content/70">
                by
                <%= if @product.artist do %>
                  <.link navigate={~p"/admin/artists/#{@product.artist}/edit"} class="hover:underline">
                    {@product.artist.nickname}
                  </.link>
                <% else %>
                  <span class="italic">No artist (orphaned product)</span>
                <% end %>
              </p>
              <p class="text-sm text-base-content/50 mt-1">
                <%= if @product.category do %>
                  {@product.category.name}
                <% else %>
                  <span class="italic">No category</span>
                <% end %>
              </p>
            </div>

            <%!-- Price --%>
            <div class="mb-6">
              <p class="text-3xl font-bold text-base-content">
                CA${Decimal.to_string(@product.price)}
              </p>
            </div>

            <%!-- Description --%>
            <div class="rounded-lg bg-base-100 mt-6">
              <h2 class="text-sm font-semibold text-base-content/60 mb-2">Description</h2>
              <p class="text-base-content/80 leading-relaxed">{@product.descr}</p>
            </div>

            <%!-- Dimensions --%>
            <div
              :if={@product.width || @product.length || @product.height}
              class="rounded-lg bg-base-100 mt-6"
            >
              <h2 class="text-sm font-semibold text-base-content/60 mb-2">Dimensions</h2>
              <p class="text-base-content/80">
                {[
                  @product.width && "W: #{Decimal.to_string(@product.width)} #{@product.units}",
                  @product.length && "L: #{Decimal.to_string(@product.length)} #{@product.units}",
                  @product.height && "H: #{Decimal.to_string(@product.height)} #{@product.units}"
                ]
                |> Enum.filter(& &1)
                |> Enum.join("; ")}
              </p>
            </div>

            <%!-- Materials --%>
            <div :if={@product.materials} class="rounded-lg bg-base-100 mt-6">
              <h2 class="text-sm font-semibold text-base-content/60 mb-2">Materials</h2>
              <p class="text-base-content/80">{@product.materials}</p>
            </div>

            <%!-- Details --%>
            <div class="rounded-lg bg-base-100 mt-6">
              <h2 class="text-sm font-semibold text-base-content/60 mb-2">Details</h2>
              <p class="text-base-content/80 leading-relaxed">{@product.details}</p>
            </div>
          </div>
        </div>
      </div>
    </Layouts.artsy_main>
    """
  end

  # The big photo: the one at `index` in medium size, or the placeholder
  # when the product has no photos.
  defp main_image_url(images, index) do
    case Enum.at(images, index) do
      nil -> Images.placeholder(:product)
      image -> Images.url(image.path, :medium)
    end
  end
end
