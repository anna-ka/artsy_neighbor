defmodule ArtsyNeighborWeb.AdminProductLive.Index do
  use ArtsyNeighborWeb, :live_view

  alias ArtsyNeighbor.Products
  alias ArtsyNeighbor.Images
  alias ArtsyNeighbor.Categories
  alias ArtsyNeighbor.HardDelete

  import ArtsyNeighborWeb.CustomComponents,
    only: [button_artsy: 1, form_table: 1, back: 1, status_actions: 1]

  import ArtsyNeighborWeb.Params, only: [parse_id: 1, clean_filters: 2]

  # The filters this page takes from its address, and what each may
  # hold (see Params.clean_filters/2). The sort choices are the ones
  # the form offers.
  @filter_rules %{
    "search" => :text,
    "artist" => :text,
    "category_id" => :id,
    "sort_by" => ["price_asc", "price_desc", "artist", "category"]
  }

  @msg_product_gone "That product doesn't exist any more. It may have just been deleted in another tab."

  @impl true
  def mount(_params, _session, socket) do
    {:ok, socket}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    categories =
      Categories.list_categories_all_status() |> Enum.map(fn cat -> {cat.name, cat.id} end)

    # Anything in the address the page can't use is left out.
    filters = clean_filters(params, @filter_rules)

    socket =
      socket
      |> assign(:page_title, "Admin - Products")
      |> assign(:categories, categories)
      |> assign(:form, to_form(filters))
      |> stream(:products, Products.filter_products_all_status(filters), reset: true)

    {:noreply, socket}
  end

  @impl true
  # Cleaned here too: a forged event could send values that can't be
  # written into an address, and push_patch would crash.
  def handle_event("filter", params, socket) do
    filters = clean_filters(params, @filter_rules)

    {:noreply, push_patch(socket, to: ~p"/admin/products?#{filters}")}
  end

  # Soft removal — sets status to :archived, reversible by editing the
  # product. Mirrors AdminArtistLive.Index's "mark removed" vs "delete" split.
  @impl true
  def handle_event("archive", %{"id" => id}, socket) do
    case find_product(id) do
      nil ->
        {:noreply, put_flash(socket, :error, @msg_product_gone)}

      product ->
        socket =
          case Products.soft_delete_product(socket.assigns.current_scope, product) do
            {:ok, _archived} ->
              socket
              |> stream_insert(:products, find_product(product.id))
              |> put_flash(:info, "Product \"#{product.title}\" has been archived.")

            {:error, reason} ->
              put_flash(socket, :error, refused_message(product, reason))
          end

        {:noreply, socket}
    end
  end

  # Reverses "archive" — see Products.restore_product/2. Lands on
  # :unavailable, not :available: making it available again is a separate
  # step (Products.publish_product/2) with no admin button yet, so
  # restoring here is a real but incomplete step, not a full undo of
  # "archive".
  #
  # restore_product/2 can return {:error, :artist_not_active} (the owning
  # artist isn't currently :active — only_available/1 would hide the
  # product regardless, so restoring it would leave a product with an
  # unreachable seller once it's published again) or
  # {:error, :category_missing} (its category was deleted out from under
  # it; the list shows such a work as "No category", and an admin gives
  # it a new one with Edit) in addition to a changeset error — handled
  # below with a flash for each rather than a MatchError.
  @impl true
  def handle_event("restore", %{"id" => id}, socket) do
    case find_product(id) do
      nil -> {:noreply, put_flash(socket, :error, @msg_product_gone)}
      product -> restore(socket, product)
    end
  end

  @impl true
  def handle_event("delete", %{"id" => id}, socket) do
    case find_product(id) do
      nil -> {:noreply, put_flash(socket, :error, @msg_product_gone)}
      product -> hard_delete(socket, product)
    end
  end

  defp restore(socket, product) do
    socket =
      case Products.restore_product(socket.assigns.current_scope, product) do
        {:ok, _restored} ->
          message =
            "Product \"#{product.title}\" has been restored to unavailable. There's no admin button yet to publish it again."

          socket
          |> stream_insert(:products, find_product(product.id))
          |> put_flash(:info, message)

        {:error, :artist_not_active} ->
          put_flash(
            socket,
            :error,
            "Could not restore \"#{product.title}\" — its artist isn't currently active."
          )

        {:error, :category_missing} ->
          put_flash(
            socket,
            :error,
            "Could not restore \"#{product.title}\" — its category no longer exists. Give it a new category with Edit, then restore it."
          )

        {:error, reason} when reason in [:unauthorized, :not_found] ->
          put_flash(socket, :error, refused_message(product, reason))

        {:error, _reason} ->
          put_flash(
            socket,
            :error,
            "Could not restore \"#{product.title}\". Please try again."
          )
      end

    {:noreply, socket}
  end

  defp hard_delete(socket, product) do
    socket =
      case Products.hard_delete_product(socket.assigns.current_scope, product) do
        {:ok, _} ->
          socket
          |> stream_delete(:products, product)
          |> put_flash(:info, "Product \"#{product.title}\" deleted successfully.")

        {:error, :unauthorized} ->
          put_flash(socket, :error, refused_message(product, :unauthorized))

        {:error, reason} ->
          put_flash(
            socket,
            :error,
            "Could not delete \"#{product.title}\": #{HardDelete.error_message(reason)}"
          )
      end

    {:noreply, socket}
  end

  # The product with this id (from the browser, or our own), with
  # everything the list shows loaded, or nil if there is none.
  defp find_product(id) do
    case parse_id(id) do
      nil -> nil
      parsed -> Products.get_product_with_associations_all_status(parsed)
    end
  end

  # For a refusal from Products (see "Who is acting" there). On this
  # page it can only mean a non-admin got in, or a product deleted in
  # another tab.
  defp refused_message(_product, :not_found), do: @msg_product_gone

  defp refused_message(product, :unauthorized) do
    "Only admins can change \"#{product.title}\"."
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.artsy_wide
      flash={@flash}
      variant="admin"
      nav_categories={@nav_categories}
      current_scope={@current_scope}
      has_unread={@has_unread_messages}
      pending_reviews_as_buyer={@pending_reviews_as_buyer}
      pending_reviews_as_vendor={@pending_reviews_as_vendor}
    >
      <div class="admin-index">
        <div>
          <.back navigate={~p"/admin"}>
            Admin Dashboard
          </.back>
        </div>

        <.header>
          {@page_title}
          <:actions>
            <.button_artsy navigate={~p"/admin/products/new"} variant="secondary">
              New Product
            </.button_artsy>
          </:actions>
        </.header>

        <section class="my-6">
          <.filter_form form={@form} categories={@categories} />
        </section>

        <div class="overflow-x-auto">
          <.form_table id="admin-products-table" rows={@streams.products}>
            <%!-- Image --%>
            <:col :let={{_dom_id, product}} label="Image" col_class="w-20">
              <div class="avatar">
                <div class="mask mask-squircle h-12 w-12">
                  <img
                    src={
                      Images.first_url(
                        product.product_images,
                        :thumb,
                        Images.placeholder(:product)
                      )
                    }
                    alt={product.title}
                  />
                </div>
              </div>
            </:col>

            <%!-- Title --%>
            <:col :let={{_dom_id, product}} label="Title" col_class="w-40">
              {product.title}
            </:col>

            <%!-- Artist --%>
            <:col :let={{_dom_id, product}} label="Artist" col_class="w-32">
              {product.artist.nickname}
            </:col>

            <%!-- Category --%>
            <:col :let={{_dom_id, product}} label="Category" col_class="w-32">
              <%= if product.category do %>
                {product.category.name}
              <% else %>
                <span class="italic">No category</span>
              <% end %>
            </:col>

            <%!-- Price --%>
            <:col :let={{_dom_id, product}} label="Price" col_class="w-24">
              ${product.price}
            </:col>

            <%!-- Status --%>
            <:col :let={{_dom_id, product}} label="Status" col_class="w-24">
              {product.status}
            </:col>

            <%!-- Actions --%>
            <:col :let={{_dom_id, product}} label="Actions" col_class="w-56">
              <.status_actions
                id={product.id}
                view_path={~p"/admin/products/#{product}"}
                edit_path={~p"/admin/products/#{product}/edit"}
                show_restore={product.status not in [:available, :draft]}
                restore_confirm={"Restore \"#{product.title}\"? Its status will change to unavailable, so it still won't be for sale: there's no admin button yet to publish it again."}
                soft_delete_event="archive"
                soft_delete_label="archive"
                soft_delete_confirm={"Archive \"#{product.title}\"? It will be hidden from the public site. This can be reversed using the restore action, though restoring only brings it back to unavailable — publishing it again is a separate step with no admin button yet."}
                hard_delete_confirm={"Permanently delete \"#{product.title}\"? This cannot be undone."}
              />
            </:col>
          </.form_table>
        </div>
      </div>
    </Layouts.artsy_wide>
    """
  end

  attr :form, Phoenix.HTML.Form, required: true
  attr :categories, :list, required: true

  def filter_form(assigns) do
    ~H"""
    <.form for={@form} id="filter-form" phx-change="filter" phx-submit="filter">
      <div class="flex flex-wrap gap-4 items-end">
        <%!-- Search --%>
        <div class="flex-1 min-w-48">
          <.input
            field={@form[:search]}
            type="text"
            label="Search"
            placeholder="Search products..."
            autocomplete="off"
            phx-debounce="500"
          />
        </div>

        <%!-- Filter by Category --%>
        <div class="min-w-48">
          <.input
            field={@form[:category_id]}
            type="select"
            label="Category"
            prompt="All categories"
            options={@categories}
          />
        </div>

        <%!-- Filter by Artist --%>
        <div class="min-w-48">
          <.input
            field={@form[:artist]}
            type="text"
            label="Artist"
            autocomplete="off"
            phx-debounce="500"
          />
        </div>

        <%!-- Sort By --%>
        <div class="min-w-48">
          <.input
            field={@form[:sort_by]}
            type="select"
            label="Sort by"
            prompt="Default"
            options={[
              {"Price: Low to High", "price_asc"},
              {"Price: High to Low", "price_desc"},
              {"Artist", "artist"},
              {"Category", "category"}
            ]}
          />
        </div>

        <%!-- Reset --%>
        <div>
          <.link patch={~p"/admin/products"} class="btn btn-ghost">Clear</.link>
        </div>
      </div>
    </.form>
    """
  end
end
