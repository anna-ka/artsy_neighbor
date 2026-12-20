defmodule ArtsyNeighborWeb.VendorLive.Dashboard do
  use ArtsyNeighborWeb, :live_view

  alias ArtsyNeighbor.Products
  alias ArtsyNeighbor.Images
  alias ArtsyNeighbor.Orders
  alias ArtsyNeighbor.Reviews
  import ArtsyNeighborWeb.CustomComponents, only: [button_artsy: 1, mediums: 1]
  import ArtsyNeighborWeb.OrderFormatters
  import ArtsyNeighborWeb.Params, only: [parse_id: 1]

  def mount(_params, _session, socket) do
    case socket.assigns.current_scope.artist do
      nil ->
        {:ok,
         socket
         |> put_flash(:info, "Please create your artist profile to get started.")
         |> redirect(to: ~p"/vendor/profile/new")}

      artist ->
        artist = ArtsyNeighbor.Artists.get_artist!(artist.id)
        products = Products.get_products_by_artist_all_status(artist.id)
        collections = Products.list_collections_for_artist(artist.id)
        recent_sales = Orders.list_recent_orders_for_artist(artist.id, 3)
        user_id = socket.assigns.current_scope.user.id
        reviewed_ids = Reviews.reviewed_order_ids_as_vendor(user_id)

        {:ok,
         assign(socket,
           artist: artist,
           products: products,
           collections: collections,
           recent_sales: recent_sales,
           reviewed_ids: reviewed_ids,
           page_title: "Artist Dashboard",
           confirming_status: false
         )}
    end
  end

  # Deletes one of the artist's own collections; its works move to the
  # default collection (Products.delete_collection/2).
  defp delete_own_collection(socket, collection) do
    case Products.delete_collection(socket.assigns.current_scope, collection) do
      {:ok, _} ->
        collections = Products.list_collections_for_artist(socket.assigns.artist.id)
        default_name = default_collection_name(collections)

        {:noreply,
         socket
         |> put_flash(
           :info,
           "Collection deleted. Its products have been moved to \"#{default_name}\"."
         )
         |> assign(collections: collections)}

      # Only a hand-made request gets here: the page has no Delete link
      # for the default collection.
      {:error, :default_collection} ->
        {:noreply,
         put_flash(socket, :error, "This collection can't be deleted, but you can rename it.")}

      # :artist_removed or :unauthorized (see Products, "Who is acting")
      {:error, reason} ->
        {:noreply, put_flash(socket, :error, Products.refused_message(reason))}
    end
  end

  # The position in `collections` of the collection with this id (as
  # sent by the browser), or nil if it isn't one of them.
  defp find_collection_index(collections, raw_id) do
    id = parse_id(raw_id)
    Enum.find_index(collections, fn collection -> collection.id == id end)
  end

  # A collection can move down unless it is the last one, or the next
  # one is the default collection (which always stays last).
  defp can_move_down?(collections, index) do
    next = Enum.at(collections, index + 1)
    next != nil and not next.is_default
  end

  defp swap_collections(socket, a, b) do
    socket.assigns.current_scope
    |> Products.swap_collection_positions(a, b)
    |> after_reordering(socket)
  end

  defp swap_products(socket, a, b) do
    socket.assigns.current_scope
    |> Products.swap_product_positions(a, b)
    |> after_reordering(socket)
  end

  # After moving a work or a collection: show the new order, or say why
  # it was refused.
  defp after_reordering({:ok, _}, socket) do
    {:noreply,
     assign(socket, collections: Products.list_collections_for_artist(socket.assigns.artist.id))}
  end

  # :artist_removed or :unauthorized (see Products, "Who is acting")
  defp after_reordering({:error, reason}, socket) do
    {:noreply, put_flash(socket, :error, Products.refused_message(reason))}
  end

  # The works of one of the artist's collections on this page, and the
  # position among them of the work with this id (both as sent by the
  # browser). {[], nil} if either isn't there (a hand-made request).
  defp find_product_index(collections, raw_collection_id, raw_product_id) do
    collection_id = parse_id(raw_collection_id)
    product_id = parse_id(raw_product_id)

    case Enum.find(collections, fn collection -> collection.id == collection_id end) do
      nil ->
        {[], nil}

      collection ->
        index = Enum.find_index(collection.products, fn p -> p.id == product_id end)
        {collection.products, index}
    end
  end

  # The name of the artist's default collection, for messages. It starts
  # as "Uncategorized", but the artist may have renamed it.
  defp default_collection_name(collections) do
    case Enum.find(collections, fn collection -> collection.is_default end) do
      nil -> ArtsyNeighbor.Artists.default_collection_name()
      default -> default.name
    end
  end

  defp create_return_to_params() do
    URI.encode_query(return_to: "/vendor", return_label: "Artist Dashboard")
  end

  def render(assigns) do
    ~H"""
    <Layouts.artsy_main
      flash={@flash}
      variant="vendor"
      nav_categories={@nav_categories}
      current_scope={@current_scope}
      has_unread={@has_unread_messages}
      pending_reviews_as_buyer={@pending_reviews_as_buyer}
      pending_reviews_as_vendor={@pending_reviews_as_vendor}
    >
      <div class="space-y-10">
        <%!-- Header --%>
        <div class="flex items-center justify-between">
          <h1 class="text-3xl font-bold">Artist Dashboard</h1>
          <.link
            navigate={~p"/vendor/profile/edit" <> "?" <> create_return_to_params()}
            class="btn btn-ghost btn-xs"
          >
            Edit profile
          </.link>
        </div>

        <%!-- Profile Card --%>
        <div class="card bg-base-200 shadow-sm">
          <div class="card-body min-w-0">
            <%!-- Small photo, whole (not cropped), on the left; name, mediums and postcode beside it --%>
            <div class="flex items-start gap-4">
              <img
                src={
                  Images.first_url(
                    @artist.artist_images,
                    :thumb,
                    Images.placeholder(:artist)
                  )
                }
                alt={@artist.nickname}
                class="max-h-28 max-w-24 shrink-0 rounded-md"
              />
              <div class="min-w-0 space-y-1">
                <h2 class="card-title break-words">{@artist.nickname}</h2>
                <p :if={mediums(@artist) != []} class="text-sm text-base-content/70">
                  {Enum.join(mediums(@artist), " · ")}
                </p>
                <p class="text-sm text-base-content/70">{@artist.area_code}</p>
              </div>
            </div>
            <%!-- Status badge and button on one row, the explanation under them (hidden while confirming) --%>
            <%!-- On the phone: a little space above and below --%>
            <div :if={not @confirming_status} class="space-y-1 py-2 sm:py-0">
              <div class="flex flex-wrap items-center gap-3">
                <.status_badge status={@artist.status} />
                <.button_artsy
                  :if={@artist.status != :removed}
                  phx-click="confirm_status_toggle"
                  variant="secondary"
                >
                  {if @artist.status == :active,
                    do: "De-activate profile",
                    else: "Activate profile"}
                </.button_artsy>
              </div>
              <p :if={@artist.status == :active} class="text-xs text-base-content/50">
                Your profile is visible to the public
              </p>
              <p :if={@artist.status == :inactive} class="text-xs text-base-content/50">
                Your profile is hidden from the public
              </p>
            </div>
            <%!-- Inline confirmation — shown after clicking the button, across the whole card --%>
            <div
              :if={@confirming_status}
              class="rounded-lg border border-warning bg-warning/10 p-4 space-y-3"
            >
              <%= if @artist.status == :active do %>
                <p class="font-semibold">Hide your profile from the public?</p>
                <p class="text-sm">
                  If you de-activate, visitors will no longer be able to find you or see your products.
                  Your work will not be lost — you can reactivate at any time.
                </p>
                <div class="flex flex-wrap gap-3">
                  <.button_artsy phx-click="toggle_status" variant="primary">
                    Yes, hide my profile
                  </.button_artsy>
                  <.button_artsy phx-click="cancel_status_toggle" variant="ghost">
                    Cancel
                  </.button_artsy>
                </div>
              <% else %>
                <p class="font-semibold">Make your profile visible to the public?</p>
                <p class="text-sm">
                  Your profile will become visible to visitors again. Products that were hidden
                  when you de-activated stay hidden for now — bringing them back individually is
                  coming soon.
                </p>
                <div class="flex flex-wrap gap-3">
                  <.button_artsy phx-click="toggle_status" variant="primary">
                    Yes, show my profile
                  </.button_artsy>
                  <.button_artsy phx-click="cancel_status_toggle" variant="ghost">
                    Cancel
                  </.button_artsy>
                </div>
              <% end %>
            </div>
            <p class="line-clamp-3">{@artist.bio}</p>
            <div class="card-actions mt-2">
              <.link
                navigate={~p"/artists/#{@artist.id}" <> "?" <> URI.encode_query(return_to: "/vendor", return_label: "Artist Dashboard", preview: "1")}
                class="btn btn-ghost btn-xs -ml-2"
              >
                Preview public profile →
              </.link>
            </div>
          </div>
        </div>

        <%!-- Products --%>
        <div>
          <div class="flex items-center justify-between mb-4">
            <h2 class="text-2xl font-semibold">Your Products</h2>
            <div class="flex gap-2">
              <div
                class="tooltip tooltip-left"
                data-tip="Create a collection of products — useful for when you have many diverse works"
              >
                <.link navigate={~p"/vendor/collections/new"} class="btn btn-secondary btn-sm">
                  + Add Collection
                </.link>
              </div>
              <.link navigate={~p"/vendor/products/new"} class="btn btn-primary btn-sm">
                + Add Product
              </.link>
            </div>
          </div>

          <%!-- One section per collection --%>
          <div class="space-y-8">
            <div :for={{collection, index} <- Enum.with_index(@collections)}>
              <%!-- Collection heading with product count + collection actions --%>
              <div class="flex items-center gap-4 border-b border-base-300 pb-2">
                <%!-- Up/down arrows to reorder collections --%>
                <%!-- The default collection always comes last (here and on
                     the public page), so it has no arrows, and the one
                     above it has no "down" --%>
                <div
                  :if={not collection.is_default}
                  class="flex flex-col tooltip tooltip-right"
                  data-tip="Reorder collections"
                >
                  <button
                    :if={index > 0}
                    type="button"
                    phx-click="move_collection_up"
                    phx-value-collectionid={collection.id}
                    class="btn btn-ghost btn-xs"
                  >
                    ↑
                  </button>
                  <button
                    :if={can_move_down?(@collections, index)}
                    type="button"
                    phx-click="move_collection_down"
                    phx-value-collectionid={collection.id}
                    class="btn btn-ghost btn-xs"
                  >
                    ↓
                  </button>
                </div>

                <h3 class="text-lg font-semibold">
                  {collection.name}
                  <span class="text-sm font-normal text-base-content/60 ml-2">
                    ({length(collection.products)})
                  </span>
                </h3>
                <%!-- Collection actions — styled as plain text links to distinguish
                       them from the product row buttons (btn btn-ghost btn-xs) below --%>
                <div class="flex gap-3">
                  <.link
                    navigate={~p"/vendor/collections/#{collection.id}/edit"}
                    class="text-xs text-secondary hover:underline"
                  >
                    Edit collection
                  </.link>
                  <%!-- The default collection can't be deleted
                       (Products.delete_collection/2 refuses it too) --%>
                  <.link
                    :if={not collection.is_default}
                    phx-click="delete_collection"
                    phx-value-id={collection.id}
                    data-confirm={"Delete \"#{collection.name}\"? Its products will be moved to your \"#{default_collection_name(@collections)}\" collection."}
                    class="text-xs text-warning hover:underline"
                  >
                    Delete collection
                  </.link>
                </div>
              </div>

              <%!-- Products table for this collection --%>
              <div class="overflow-x-auto">
                <table class="table table-zebra">
                  <thead>
                    <tr>
                      <th></th>
                      <th>Product</th>
                      <th>Category</th>
                      <th>Price</th>
                      <th></th>
                    </tr>
                  </thead>
                  <tbody>
                    <tr :if={collection.products == []}>
                      <td colspan="5" class="text-center text-base-content/50 py-6">
                        No products yet.
                        <.link navigate={~p"/vendor/products/new"} class="link link-primary ml-1">
                          Add one
                        </.link>
                      </td>
                    </tr>
                    <tr :for={{product, product_index} <- Enum.with_index(collection.products)}>
                      <%!-- Arrow column — reorder products within this collection --%>
                      <td class="w-8">
                        <div class="flex flex-col tooltip tooltip-right" data-tip="Reorder products">
                          <button
                            :if={product_index > 0}
                            type="button"
                            phx-click="move_product_up"
                            phx-value-productid={product.id}
                            phx-value-collectionid={collection.id}
                            class="btn btn-ghost btn-xs"
                          >
                            ↑
                          </button>
                          <button
                            :if={product_index < length(collection.products) - 1}
                            type="button"
                            phx-click="move_product_down"
                            phx-value-productid={product.id}
                            phx-value-collectionid={collection.id}
                            class="btn btn-ghost btn-xs"
                          >
                            ↓
                          </button>
                        </div>
                      </td>
                      <td>
                        <div class="flex items-center gap-3">
                          <%= if thumb_url = Images.first_url(product.product_images, :thumb) do %>
                            <img
                              src={thumb_url}
                              alt={product.title}
                              class="w-12 h-12 object-cover rounded"
                            />
                          <% else %>
                            <div class="w-12 h-12 bg-base-300 rounded flex items-center justify-center text-xs text-base-content/40">
                              No img
                            </div>
                          <% end %>
                          <span class="font-medium">{product.title}</span>
                          <span
                            :if={product.status != :available}
                            class="badge badge-warning badge-sm"
                          >
                            {product.status}
                          </span>
                        </div>
                      </td>
                      <td>{product.category && product.category.name}</td>
                      <td>${product.price}</td>
                      <td>
                        <div class="flex gap-2 justify-end">
                          <%!-- preview=1: the artist's own preview, so a draft or
                               hidden work opens too (a work for sale looks as usual) --%>
                          <.link
                            navigate={
                              ~p"/products/#{product.id}" <> "?preview=1&" <> create_return_to_params()
                            }
                            class="btn btn-ghost btn-xs"
                          >
                            View
                          </.link>
                          <.link
                            navigate={~p"/vendor/products/#{product.id}/edit" <> "?" <> create_return_to_params()}
                            class="btn btn-ghost btn-xs"
                          >
                            Edit
                          </.link>
                          <.link
                            phx-click="archive_product"
                            phx-value-id={product.id}
                            data-confirm="Archive this listing?"
                            data-confirm-detail="It will be hidden from the public site. This can be undone, but not by you yet — contact an admin to restore it."
                            data-confirm-yes="Yes, archive"
                            class="btn btn-ghost btn-xs text-warning"
                          >
                            Archive
                          </.link>
                        </div>
                      </td>
                    </tr>
                  </tbody>
                </table>
              </div>
            </div>
          </div>
        </div>

        <%!-- Sales History --%>
        <div>
          <h2 class="text-2xl font-semibold mb-4">Recent Sales</h2>

          <div :if={@pending_reviews_as_vendor > 0} class="alert alert-warning mb-4">
            <.icon name="hero-exclamation-triangle" class="size-5 shrink-0" />
            <span>
              You have {@pending_reviews_as_vendor} completed sale{if @pending_reviews_as_vendor != 1,
                do: "s"} awaiting your review.
              Click an order to leave your feedback.
            </span>
          </div>

          <p :if={@recent_sales == []} class="text-base-content/50 py-4">No sales yet.</p>

          <div class="flex flex-col divide-y divide-base-200">
            <.link
              :for={order <- @recent_sales}
              navigate={~p"/vendor/orders/#{order.id}"}
              class="flex items-center gap-4 py-4 px-3 rounded-lg hover:bg-base-200 transition-colors"
            >
              <div class="flex-1 min-w-0">
                <p class="font-semibold text-base-content">{order.buyer.username}</p>
                <p class="text-sm text-base-content/60 truncate">{item_summary(order.items)}</p>
                <p class="text-xs text-base-content/40 mt-0.5">{format_date(order.inserted_at)}</p>
              </div>
              <div class="flex items-center gap-3 shrink-0">
                <%= if order.status == :completed && Reviews.review_window_open?(order) do %>
                  <%= if order.id in @reviewed_ids do %>
                    <span class="badge badge-success badge-sm">Reviewed ✓</span>
                  <% else %>
                    <span class="badge badge-warning badge-sm">Review pending</span>
                  <% end %>
                <% end %>
                <span class="font-medium text-base-content text-sm">
                  CA${Decimal.to_string(order.total)}
                </span>
                <span class={"badge #{order_badge(order.status)}"}>{order.status}</span>
              </div>
            </.link>
          </div>
          <div :if={@recent_sales != []} class="mt-3 text-right">
            <.link navigate={~p"/vendor/orders"} class="text-sm text-primary hover:underline">
              View all sales →
            </.link>
          </div>
        </div>
      </div>
    </Layouts.artsy_main>
    """
  end

  attr :status, :atom, values: [:active, :inactive, :removed], default: :inactive
  attr :class, :string, default: nil

  def status_badge(assigns) do
    ~H"""
    <span class={[
      "w-fit rounded-md px-2 py-1 text-xs font-medium uppercase inline-block border",
      @status == :active && "text-lime-600 border-lime-600",
      @status == :inactive && "text-amber-600 border-amber-600",
      @status == :removed && "text-gray-500 border-gray-400",
      @class
    ]}>
      {@status}
    </span>
    """
  end

  def handle_event("confirm_status_toggle", _params, socket) do
    {:noreply, assign(socket, :confirming_status, true)}
  end

  def handle_event("cancel_status_toggle", _params, socket) do
    {:noreply, assign(socket, :confirming_status, false)}
  end

  def handle_event("toggle_status", _params, socket) do
    artist = socket.assigns.artist
    new_status = if artist.status == :active, do: :inactive, else: :active

    # Deactivating goes through Artists.deactivate_artist/1, which also
    # cascades the artist's :available products to :unavailable — without
    # this, de-activating hid the profile but left products fully visible
    # in public search. Activating goes through activate_artist/1, which
    # needs a profile photo.
    result =
      if new_status == :inactive do
        ArtsyNeighbor.Artists.deactivate_artist(artist)
      else
        ArtsyNeighbor.Artists.activate_artist(artist)
      end

    case result do
      {:ok, updated_artist} ->
        message =
          if new_status == :active,
            do: "Your profile is now visible to the public.",
            else: "Your profile is now hidden from the public."

        {:noreply,
         socket
         |> assign(:artist, updated_artist)
         |> assign(:confirming_status, false)
         |> put_flash(:info, message)}

      {:error, error} ->
        {:noreply,
         socket
         |> assign(:confirming_status, false)
         |> put_flash(:error, activation_error_message(error))}
    end
  end

  # Moving a work swaps it with its neighbour in the same collection.
  # Only among the works on this page (socket.assigns.collections); an
  # id that isn't one of them (a hand-made request) does nothing.
  def handle_event("move_product_up", %{"productid" => pid, "collectionid" => cid}, socket) do
    {products, index} = find_product_index(socket.assigns.collections, cid, pid)

    if index && index > 0 do
      swap_products(socket, Enum.at(products, index), Enum.at(products, index - 1))
    else
      {:noreply, socket}
    end
  end

  def handle_event("move_product_down", %{"productid" => pid, "collectionid" => cid}, socket) do
    {products, index} = find_product_index(socket.assigns.collections, cid, pid)

    if index && index < length(products) - 1 do
      swap_products(socket, Enum.at(products, index), Enum.at(products, index + 1))
    else
      {:noreply, socket}
    end
  end

  # Moving a collection swaps it with its neighbour. Only among the
  # artist's own collections (socket.assigns.collections), and never
  # with the default one, which stays last (see can_move_down?/2). An id
  # that isn't one of them (a hand-made request) does nothing.
  def handle_event("move_collection_up", %{"collectionid" => id}, socket) do
    collections = socket.assigns.collections
    index = find_collection_index(collections, id)

    if (index && index > 0) and not Enum.at(collections, index).is_default do
      swap_collections(socket, Enum.at(collections, index), Enum.at(collections, index - 1))
    else
      {:noreply, socket}
    end
  end

  def handle_event("move_collection_down", %{"collectionid" => id}, socket) do
    collections = socket.assigns.collections
    index = find_collection_index(collections, id)

    if index && can_move_down?(collections, index) do
      swap_collections(socket, Enum.at(collections, index), Enum.at(collections, index + 1))
    else
      {:noreply, socket}
    end
  end

  def handle_event("delete_collection", %{"id" => id}, socket) do
    case Products.get_own_collection(socket.assigns.current_scope, parse_id(id)) do
      # Gone already (e.g. deleted in another tab), or a forged id
      # (someone else's collection, or not a number).
      nil ->
        {:noreply,
         socket
         |> put_flash(:error, "That collection isn't one of yours, or doesn't exist any more.")
         |> assign(collections: Products.list_collections_for_artist(socket.assigns.artist.id))}

      collection ->
        delete_own_collection(socket, collection)
    end
  end

  # Soft removal — vendors archive their own listings rather than hard
  # deleting them. A true, irreversible delete (Products.hard_delete_product/2)
  # is admin-only, same split as Artists.soft_delete_artist/1 vs. hard_delete_artist/1.
  def handle_event("archive_product", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope

    case Products.get_own_product(scope, parse_id(id)) do
      # Someone else's work, a deleted one, or not a number.
      nil ->
        {:noreply, put_flash(socket, :error, "That work isn't one of yours.")}

      product ->
        case Products.soft_delete_product(scope, product) do
          {:ok, _} ->
            products = Products.get_products_by_artist_all_status(socket.assigns.artist.id)
            collections = Products.list_collections_for_artist(socket.assigns.artist.id)
            {:noreply, assign(socket, products: products, collections: collections)}

          # :artist_removed (see Products, "Who is acting")
          {:error, reason} ->
            {:noreply, put_flash(socket, :error, Products.refused_message(reason))}
        end
    end
  end

  # A profile can't go public without a profile photo
  # (Artists.update_artist/2); say so, and where to add one. Anything
  # else is unexpected.
  defp activation_error_message(%Ecto.Changeset{} = changeset) do
    photo_message = ArtsyNeighbor.Artists.needs_profile_photo_message()

    status_errors =
      for {:status, {message, _details}} <- changeset.errors do
        message
      end

    cond do
      # Removed by an admin since this page opened (activate_artist/1
      # reads the profile again, under a lock). First: a removed profile
      # may also lack a photo, but adding one wouldn't help.
      changeset.data.status == :removed ->
        ArtsyNeighbor.Artists.removed_message()

      photo_message in status_errors ->
        photo_message <> " You can add one under Edit profile."

      true ->
        "Something went wrong. Please try again."
    end
  end

  # The profile wasn't public any more when "hide" was pressed (e.g.
  # hidden in another tab, or removed by an admin since this page opened).
  defp activation_error_message(:not_active) do
    "Your profile is not public at the moment, so there was nothing to hide."
  end

  defp activation_error_message(_other), do: "Something went wrong. Please try again."
end
