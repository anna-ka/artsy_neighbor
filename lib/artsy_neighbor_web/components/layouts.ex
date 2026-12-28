defmodule ArtsyNeighborWeb.Layouts do
  @moduledoc """
  This module holds layouts and related functionality
  used by your application.
  """
  use ArtsyNeighborWeb, :html

  # <.placeholder> for header and footer links to things not built yet.
  import ArtsyNeighborWeb.CustomComponents, only: [placeholder: 1]

  # Embed all files in layouts/* within this module.
  # The default root.html.heex file contains the HTML
  # skeleton of your application, namely HTML headers
  # and other static content.
  embed_templates "layouts/*"

  @doc """
  Base layout with navigation and footer.
  This is used as a wrapper by artsy_main and artsy_wide layouts.
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"

  attr :variant, :string,
    default: "public",
    values: ["public", "admin", "vendor"],
    doc:
      "the layout variant to render, which can be used to conditionally show/hide elements based on user role"

  attr :nav_categories, :list, default: [], doc: "list of categories for the nav category bar"
  attr :current_scope, :map, default: nil
  attr :has_unread, :boolean, default: false
  attr :pending_reviews_as_buyer, :integer, default: 0
  attr :pending_reviews_as_vendor, :integer, default: 0
  slot :inner_block, required: true

  def navlayout(assigns) do
    ~H"""
    <%!-- Faint water in the side margins, fixed behind the whole page
         (see "Water" in app.css). --%>
    <div class="page-sides" aria-hidden="true">
      <div class="sides-photo water-mask"></div>
      <div class="sides-fade"></div>
    </div>

    <%!-- The "site hat": header and category bar, with the same water
         behind them, fading into the page colour towards the bottom.
         On phones it stays at the top of the screen; the category bar
         slides away while scrolling down and comes back on scrolling up
         ("The phone header" in assets/js/app.js, CSS "Phone header"). --%>
    <div id="site-hat" class="site-hat">
      <div class="hat-photo water-mask" aria-hidden="true"></div>
      <div class="hat-fade" aria-hidden="true"></div>

      <header class="site-header">
        <div class="site-header-row">
          <.link
            navigate={~p"/"}
            class="brand"
            aria-label={ArtsyNeighbor.platform_name() <> ", home page"}
          >
            <%!-- The logo is still a draft (the final one is being made). --%>
            <%!-- <img src={~p"/images/site/logo-v2-pastely-trimmed.png"} alt="" class="brand-logo" /> --%>
            <img src={~p"/images/site/seal-transparent-trimmed.png"} alt="" class="brand-logo" />
            <%!-- <img src={~p"/images/site/logo-3-linear-trimmed.png"} alt="" class="brand-logo" /> --%>
            <%!-- <img src={~p"/images/site/logo-draft.png"} alt="" class="brand-logo" /> --%>
            <.wordmark />
          </.link>

          <%!-- Search isn't built yet. The box can't be typed into
             (readonly), so nobody types a search that goes nowhere.
             Two versions: the wide one with its button (CSS hides it on
             phones) and a short one for phones (hidden on wider screens). --%>
          <.placeholder what="Search">
            <label class="header-search-box desktop-only">
              <.icon name="hero-magnifying-glass" class="size-[18px] flex-none" />
              <input
                type="search"
                name="q"
                placeholder="What are you looking for?"
                aria-label="Search"
                readonly
              />
            </label>
            <button
              type="button"
              class="btn-base btn-ordinary header-search-button desktop-only"
            >
              Search
            </button>
            <label class="header-search-box phone-only">
              <.icon name="hero-magnifying-glass" class="size-[18px] flex-none" />
              <input type="search" name="q" placeholder="Search art" aria-label="Search" readonly />
            </label>
          </.placeholder>

          <.header_links
            current_scope={@current_scope}
            has_unread={@has_unread}
            pending_reviews_as_buyer={@pending_reviews_as_buyer}
            pending_reviews_as_vendor={@pending_reviews_as_vendor}
          />

          <.phone_menu
            current_scope={@current_scope}
            nav_categories={@nav_categories}
            has_unread={@has_unread}
            pending_reviews_as_buyer={@pending_reviews_as_buyer}
            pending_reviews_as_vendor={@pending_reviews_as_vendor}
          />
        </div>
      </header>

      <%!-- Category bar: starts under the site name. On phones it scrolls
         sideways, with "«" / "»" buttons that show only when there is more
         in their direction (the ScrollRow hook in assets/js/app.js). --%>
      <nav
        id="category-bar"
        class="category-bar"
        aria-label="Categories"
        phx-hook="ScrollRow"
        phx-update="ignore"
      >
        <ul class="category-bar-track" data-scroll-track>
          <li><.link navigate={~p"/categories"}>All categories</.link></li>
          <li :for={category <- @nav_categories}>
            <.link navigate={~p"/products?#{[category_id: category.id]}"}>{category.name}</.link>
          </li>
        </ul>
        <button
          type="button"
          class="category-bar-button category-bar-less"
          data-scroll-less
          aria-label="Previous categories"
          hidden
        >
          «
        </button>
        <button
          type="button"
          class="category-bar-button category-bar-more"
          data-scroll-more
          aria-label="More categories"
          hidden
        >
          »
        </button>
      </nav>
    </div>

    <div :if={@variant == "admin"} class="admin-strip">Admin</div>

    <!-- Main content area (customized by child layouts) -->
    {render_slot(@inner_block)}

    <%!-- Footer, as in the mockups. Only "Contact" leads to a real page
       so far; the others are placeholders until their pages exist. --%>
    <footer class="site-footer">
      <div class="site-footer-inner">
        <nav aria-label="Footer" class="site-footer-cols">
          <div>
            <h2 class="site-footer-heading">Company</h2>
            <ul>
              <li>
                <.placeholder what="About us page"><a href="#">About us</a></.placeholder>
              </li>
              <li>
                <.placeholder what="Our mission page"><a href="#">Our mission</a></.placeholder>
              </li>
              <li><.link href={~p"/contactus"}>Contact</.link></li>
            </ul>
          </div>
          <div>
            <h2 class="site-footer-heading">Legal</h2>
            <ul>
              <li>
                <.placeholder what="User agreement"><a href="#">User agreement</a></.placeholder>
              </li>
              <li>
                <.placeholder what="Privacy policy"><a href="#">Privacy policy</a></.placeholder>
              </li>
              <li>
                <.placeholder what="Terms of service"><a href="#">Terms of service</a></.placeholder>
              </li>
            </ul>
          </div>
          <div>
            <h2 class="site-footer-heading">Follow us</h2>
            <ul>
              <li>
                <.placeholder what="Our Facebook page"><a href="#">Facebook</a></.placeholder>
              </li>
              <li>
                <.placeholder what="Our Instagram page"><a href="#">Instagram</a></.placeholder>
              </li>
            </ul>
          </div>
        </nav>
        <p class="site-footer-copy">
          © {Date.utc_today().year} {ArtsyNeighbor.platform_name()} — art from your neighbours in Victoria, BC
        </p>
      </div>
    </footer>

    <.flash_group flash={@flash} />
    """
  end

  # The header's links. Visitors: About us · Artists · Offer art · Log in ·
  # Register. Logged in: About us · Artists · Offer art (or "Your shop" for
  # artists) · Messages · Orders · Admin (admins only) · Account. Plain
  # links, no drop-down menus (decided in Phase D of
  # docs/plans/2026-10-15-theme-and-components.md). Wider screens only:
  # on phones CSS hides these and phone_menu shows instead.
  attr :current_scope, :map, default: nil
  attr :has_unread, :boolean, default: false
  attr :pending_reviews_as_buyer, :integer, default: 0
  attr :pending_reviews_as_vendor, :integer, default: 0

  defp header_links(assigns) do
    user = assigns.current_scope && assigns.current_scope.user
    artist = assigns.current_scope && assigns.current_scope.artist
    admin = assigns.current_scope && assigns.current_scope.admin

    assigns =
      assign(assigns, logged_in: user != nil, artist?: artist != nil, admin?: admin == true)

    ~H"""
    <nav aria-label="Site" class="header-links desktop-only">
      <.placeholder what="About us page">
        <a href="#">About us</a>
      </.placeholder>
      <.link navigate={~p"/artists"}>Artists</.link>
      <.link :if={!@artist?} navigate={~p"/offer-art"}>Offer art</.link>

      <%= if @logged_in do %>
        <.link navigate={~p"/messages"}>
          Messages
          <span :if={@has_unread} class="header-dot header-dot-unread" aria-hidden="true"></span>
          <span :if={@has_unread} class="sr-only">(new messages)</span>
        </.link>
        <.link navigate={~p"/orders"}>
          Orders
          <span
            :if={@pending_reviews_as_buyer > 0}
            class="header-dot header-dot-review"
            aria-hidden="true"
          ></span>
          <span :if={@pending_reviews_as_buyer > 0} class="sr-only">(a review to write)</span>
        </.link>
        <.link :if={@artist?} navigate={~p"/vendor"}>
          Your shop
          <span
            :if={@pending_reviews_as_vendor > 0}
            class="header-dot header-dot-review"
            aria-hidden="true"
          ></span>
          <span :if={@pending_reviews_as_vendor > 0} class="sr-only">(a review to write)</span>
        </.link>
        <.link :if={@admin?} navigate={~p"/admin"}>Admin</.link>
        <.link navigate={~p"/account"}>Account</.link>
      <% else %>
        <.link navigate={~p"/users/log-in"}>Log in</.link>
        <.link navigate={~p"/users/register"}>Register</.link>
      <% end %>
    </nav>
    """
  end

  # The phone header's right end (CSS hides it on wider screens, where
  # header_links shows instead): a person icon ("Account", or "Log in"
  # for visitors) and a "Menu" button that opens a panel under the
  # header. The panel starts with the categories (the same ones as the
  # category bar, which slides away while scrolling), then the site's
  # links in the order agreed on 2026-12-22 (NOTES, first round, step 3).
  # Opening and closing: "The phone header" in assets/js/app.js (a
  # script for the whole page, not a hook, so it works on pages without
  # LiveView too, such as the contact page).
  # A dot on "Menu" when something inside has one: red for new messages
  # (it wins), ochre for a review to write.
  attr :current_scope, :map, default: nil
  attr :nav_categories, :list, default: []
  attr :has_unread, :boolean, default: false
  attr :pending_reviews_as_buyer, :integer, default: 0
  attr :pending_reviews_as_vendor, :integer, default: 0

  defp phone_menu(assigns) do
    user = assigns.current_scope && assigns.current_scope.user
    artist = assigns.current_scope && assigns.current_scope.artist
    admin = assigns.current_scope && assigns.current_scope.admin

    review_to_write? =
      assigns.pending_reviews_as_buyer > 0 or assigns.pending_reviews_as_vendor > 0

    menu_dot =
      cond do
        assigns.has_unread -> :unread
        review_to_write? -> :review
        true -> nil
      end

    assigns =
      assign(assigns,
        logged_in: user != nil,
        artist?: artist != nil,
        admin?: admin == true,
        menu_dot: menu_dot
      )

    ~H"""
    <div id="phone-menu" class="phone-menu phone-only">
      <.link
        navigate={if @logged_in, do: ~p"/account", else: ~p"/users/log-in"}
        class="phone-icon-button"
      >
        <.icon name="hero-user" class="size-6" />
        <span>{if @logged_in, do: "Account", else: "Log in"}</span>
      </.link>

      <button
        type="button"
        class="phone-icon-button"
        aria-expanded="false"
        aria-controls="phone-menu-panel"
        data-menu-button
      >
        <.icon name="hero-bars-3" class="size-6" />
        <span>Menu</span>
        <span :if={@menu_dot == :unread} class="header-dot header-dot-unread" aria-hidden="true"></span>
        <span :if={@menu_dot == :unread} class="sr-only">(new messages)</span>
        <span :if={@menu_dot == :review} class="header-dot header-dot-review" aria-hidden="true"></span>
        <span :if={@menu_dot == :review} class="sr-only">(a review to write)</span>
      </button>

      <nav id="phone-menu-panel" class="phone-menu-panel" aria-label="Menu">
        <h2 class="phone-menu-heading">Categories</h2>
        <ul class="phone-menu-categories">
          <li><.link navigate={~p"/categories"}>All categories</.link></li>
          <li :for={category <- @nav_categories}>
            <.link navigate={~p"/products?#{[category_id: category.id]}"}>{category.name}</.link>
          </li>
        </ul>

        <ul class="phone-menu-links">
          <%= if @logged_in do %>
            <li>
              <.placeholder what="About us page"><a href="#">About us</a></.placeholder>
            </li>
            <li><.link navigate={~p"/artists"}>Artists</.link></li>
            <li><.link navigate={~p"/account"}>Account</.link></li>
            <li :if={@artist?}>
              <.link navigate={~p"/vendor"}>
                Your shop
                <span :if={@pending_reviews_as_vendor > 0} class="menu-badge menu-badge-review">
                  Review to write
                </span>
              </.link>
            </li>
            <li :if={!@artist?}><.link navigate={~p"/offer-art"}>Offer art</.link></li>
            <li>
              <.link navigate={~p"/orders"}>
                Orders
                <span :if={@pending_reviews_as_buyer > 0} class="menu-badge menu-badge-review">
                  Review to write
                </span>
              </.link>
            </li>
            <li>
              <.link navigate={~p"/messages"}>
                Messages <span :if={@has_unread} class="menu-badge menu-badge-unread">New</span>
              </.link>
            </li>
            <li :if={@admin?}><.link navigate={~p"/admin"}>Admin</.link></li>
          <% else %>
            <li><.link navigate={~p"/users/log-in"}>Log in</.link></li>
            <li><.link navigate={~p"/users/register"}>Register</.link></li>
            <li>
              <.placeholder what="About us page"><a href="#">About us</a></.placeholder>
            </li>
            <li><.link navigate={~p"/artists"}>Artists</.link></li>
            <li><.link navigate={~p"/offer-art"}>Offer art</.link></li>
          <% end %>
        </ul>
      </nav>
    </div>
    """
  end

  # The site name, "localpalette", with each letter moved up or down along
  # one gentle wave (2px each way) and leaning 5° to the right, like letters
  # floating on water. Chosen in docs/design/mockups/wordmark.html; the
  # mockups do the same with a script (setUpWordmark in mockup.js), here
  # the server works out each letter's place. Screen readers get the
  # name from the link around it (aria-label), not letter by letter.
  defp wordmark(assigns) do
    letters = String.graphemes("localpalette")
    last_index = length(letters) - 1

    styled_letters =
      letters
      |> Enum.with_index()
      |> Enum.map(fn {letter, index} -> {letter, wave_letter_style(index, last_index)} end)

    assigns = assign(assigns, :letters, styled_letters)

    ~H"""
    <span class="wordmark" aria-hidden="true">
      <span
        :for={{letter, style} <- @letters}
        class="wave-letter"
        style={style}
      >
        {letter}
      </span>
    </span>
    """
  end

  # One letter's place on the wave: the word spans one full wave, from the
  # first letter (index 0) to the last.
  defp wave_letter_style(index, last_index) do
    angle = index / last_index * 2 * :math.pi()
    shift_up = Float.round(-2 * :math.sin(angle), 2)
    "transform: translateY(#{shift_up}px) skewX(-5deg)"
  end

  @doc """
  Standard content layout with max-width constraint.
  Uses navlayout for navigation and footer.
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"

  attr :current_scope, :map,
    default: nil,
    doc: "the current [scope](https://hexdocs.pm/phoenix/scopes.html)"

  attr :variant, :string,
    default: "public",
    values: ["public", "admin", "vendor"],
    doc:
      "the layout variant to render, which can be used to conditionally show/hide elements based on user role. This is passed down to navlayout to allow for styling adjustments based on user role."

  attr :nav_categories, :list, default: []
  attr :has_unread, :boolean, default: false
  attr :pending_reviews_as_buyer, :integer, default: 0
  attr :pending_reviews_as_vendor, :integer, default: 0

  # Restyled pages (Phase E) set their own space at the top and turn
  # this off; the rest keep the old 80px until they are restyled.
  attr :top_space, :boolean,
    default: true,
    doc: "false drops the 80px space above the page"

  slot :inner_block, required: true

  def artsy_main(assigns) do
    ~H"""
    <.navlayout
      flash={@flash}
      variant={@variant}
      nav_categories={@nav_categories}
      current_scope={@current_scope}
      has_unread={@has_unread}
      pending_reviews_as_buyer={@pending_reviews_as_buyer}
      pending_reviews_as_vendor={@pending_reviews_as_vendor}
    >
      <main class={["main-column", if(@top_space, do: "py-20", else: "pb-20")]}>
        {render_slot(@inner_block)}
      </main>
    </.navlayout>
    """
  end

  @doc """
  Full-width content layout for admin tables and wide content.
  Uses navlayout for navigation and footer.

  Mostly used for redering very wide tables.
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"

  attr :current_scope, :map,
    default: nil,
    doc: "the current [scope](https://hexdocs.pm/phoenix/scopes.html)"

  attr :variant, :string,
    default: "public",
    values: ["public", "admin", "vendor"],
    doc:
      "the layout variant to render, which can be used to conditionally show/hide elements based on user role. This is passed down to navlayout to allow for styling adjustments based on user role."

  attr :nav_categories, :list, default: []
  attr :has_unread, :boolean, default: false
  attr :pending_reviews_as_buyer, :integer, default: 0
  attr :pending_reviews_as_vendor, :integer, default: 0

  slot :inner_block, required: true

  def artsy_wide(assigns) do
    ~H"""
    <.navlayout
      flash={@flash}
      variant={@variant}
      nav_categories={@nav_categories}
      current_scope={@current_scope}
      has_unread={@has_unread}
      pending_reviews_as_buyer={@pending_reviews_as_buyer}
      pending_reviews_as_vendor={@pending_reviews_as_vendor}
    >
      <main class="w-full">
        <div class="w-full py-20 bg-base-100">
          {render_slot(@inner_block)}
        </div>
      </main>
    </.navlayout>
    """
  end

  @doc """
  Renders your app layout.

  This function is typically invoked from every template,
  and it often contains your application menu, sidebar,
  or similar.

  ## Examples

      <Layouts.app flash={@flash}>
        <h1>Content</h1>
      </Layouts.app>

  """
  attr :flash, :map, required: true, doc: "the map of flash messages"

  attr :current_scope, :map,
    default: nil,
    doc: "the current [scope](https://hexdocs.pm/phoenix/scopes.html)"

  slot :inner_block, required: true

  def app(assigns) do
    ~H"""
    <header class="navbar px-4 sm:px-6 lg:px-8">
      <div class="flex-1">
        <a href="/" class="flex-1 flex w-fit items-center gap-2">
          <img src={~p"/images/site/logo.svg"} width="36" />
          <span class="text-sm font-semibold">v{Application.spec(:phoenix, :vsn)}</span>
        </a>
      </div>
      <div class="flex-none">
        <ul class="flex flex-column px-1 space-x-4 items-center">
          <li>
            <a href="https://phoenixframework.org/" class="btn btn-ghost">Website</a>
          </li>
          <li>
            <a href="https://github.com/phoenixframework/phoenix" class="btn btn-ghost">GitHub</a>
          </li>
          <li>
            <a href="https://hexdocs.pm/phoenix/overview.html" class="btn btn-primary">
              Get Started <span aria-hidden="true">&rarr;</span>
            </a>
          </li>
        </ul>
      </div>
    </header>

    <main class="px-4 py-20 sm:px-6 lg:px-8">
      <div class="mx-auto max-w-2xl space-y-4">
        {render_slot(@inner_block)}
      </div>
    </main>

    <.flash_group flash={@flash} />
    """
  end

  @doc """
  Shows the page's messages ("flash"), plus the two built-in ones for a
  lost connection.

  The messages stay on screen even when the page is scrolled down, in one
  column centred across the window (`msg-column`), one under the other
  when there are several. The column has two groups: warnings and errors
  (`msg-alerts`) first, so they are seen first, then success and
  information. The column starts a quarter of the way down the window;
  warnings and errors are solid, success and information tinted (rules
  under "Messages" in `assets/css/app.css`).

  The empty space around the messages lets clicks through to the page
  (`pointer-events-none`); the messages themselves take clicks again
  (`pointer-events-auto` in `<.flash>`).

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div
      id={@id}
      class="msg-column fixed inset-0 z-50 flex flex-col items-center gap-3 pointer-events-none"
    >
      <div aria-live="polite" class="msg-group msg-alerts">
        <.flash kind={:warning} flash={@flash} />
        <.flash kind={:error} flash={@flash} />

        <.flash
          id="client-error"
          kind={:error}
          title={gettext("We can't find the internet.")}
          phx-disconnected={
            show_message(".phx-client-error #client-error") |> JS.remove_attribute("hidden")
          }
          phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
          hidden
        >
          {gettext("Trying to reconnect…")}
          <.icon name="hero-arrow-path" class="ml-1 size-4 align-[-3px] motion-safe:animate-spin" />
        </.flash>

        <.flash
          id="server-error"
          kind={:error}
          title={gettext("Something went wrong on our side.")}
          phx-disconnected={
            show_message(".phx-server-error #server-error") |> JS.remove_attribute("hidden")
          }
          phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
          hidden
        >
          {gettext("Trying to reconnect…")}
          <.icon name="hero-arrow-path" class="ml-1 size-4 align-[-3px] motion-safe:animate-spin" />
        </.flash>
      </div>

      <div aria-live="polite" class="msg-group">
        <.flash kind={:success} flash={@flash} />
        <.flash kind={:info} flash={@flash} />
      </div>
    </div>
    """
  end

  # Shows a hidden message, like CoreComponents.show/2 but as a row
  # (display: flex). JS.show on its own sets display: block, which would
  # stack the message's icon, words and "Close" on top of each other.
  defp show_message(selector) do
    JS.show(
      to: selector,
      display: "flex",
      time: 300,
      transition:
        {"transition-all ease-out duration-300",
         "opacity-0 translate-y-4 sm:translate-y-0 sm:scale-95",
         "opacity-100 translate-y-0 sm:scale-100"}
    )
  end
end
