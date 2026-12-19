defmodule ArtsyNeighborWeb.ProductLive.Index do
  use ArtsyNeighborWeb, :live_view

  alias ArtsyNeighbor.Products
  alias ArtsyNeighborWeb.Params
  import ArtsyNeighborWeb.CustomComponents, only: [product_card: 1]

  # The filters this page takes from its address, and what each may
  # hold (see Params.clean_filters/2). The sort choices are the ones
  # the form offers.
  @filter_rules %{
    "search" => :text,
    "artist" => :text,
    "category_id" => :id,
    "sort_by" => ["newest", "price_asc", "price_desc", "artist", "category"]
  }

  # mount
  def mount(_params, _session, socket) do
    {:ok, socket}
  end

  def handle_params(params, _uri, socket) do
    categories =
      ArtsyNeighbor.Categories.list_categories() |> Enum.map(fn cat -> {cat.name, cat.id} end)

    # Anything in the address the page can't use is left out, so an odd
    # address shows the works unfiltered instead of crashing.
    filters = Params.clean_filters(params, @filter_rules)

    socket =
      socket
      |> stream(:products, Products.filter_products(filters), reset: true)
      |> assign(categories: categories)
      |> assign(form: to_form(filters))
      |> assign(category: chosen_category(filters))

    {:noreply, socket}
  end

  # The category the works are filtered by, if any, for the heading: the
  # menu's category links and the category tiles open this page with
  # one. nil without a category, or for one that isn't active.
  defp chosen_category(%{"category_id" => id}), do: ArtsyNeighbor.Categories.get_category(id)
  defp chosen_category(_filters), do: nil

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
      <%!-- With a category chosen, the heading names it, with the
           description the site's team wrote for it. --%>
      <section id="works-heading">
        <%= if @category do %>
          <h1 class="text-4xl font-bold mt-6 text-black">{@category.name}</h1>
          <p :if={@category.description} class="mt-2 text-lg">{@category.description}</p>
        <% else %>
          <h1 class="text-4xl font-bold mt-6 text-black">List of products</h1>
        <% end %>
      </section>

      <section class="my-6">
        <%!-- FCC FORM --%>
        <.filter_form form={@form} categories={@categories} />
      </section>

      <section>
        <div
          class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-6"
          id="products-list"
          phx-update="stream"
        >
          <.product_card
            :for={{dom_id, product} <- @streams.products}
            product={product}
            dom_id={dom_id}
          />
        </div>
      </section>
    </Layouts.artsy_main>
    """
  end

  @doc """
  Renders the product filtering form. Expect "form" in the assigns.

  """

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
            phx-debounce="1000"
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
            prompt="All artists"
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
              {"Newest first", "newest"},
              {"Price: Low to High", "price_asc"},
              {"Price: High to Low", "price_desc"},
              {"Artist", "artist"},
              {"Category", "category"}
            ]}
          />
        </div>

        <%!-- Reset --%>
        <div>
          <.link patch={~p"/products"} class="btn btn-ghost">Clear</.link>
        </div>
      </div>
    </.form>
    """
  end

  # The form changed: put its filters in the address, which reloads the
  # works. Cleaned here too: a forged event could send values that
  # can't be written into an address, and push_patch would crash.
  def handle_event("filter", params, socket) do
    filters = Params.clean_filters(params, @filter_rules)

    {:noreply, push_patch(socket, to: ~p"/products?#{filters}")}
  end
end
