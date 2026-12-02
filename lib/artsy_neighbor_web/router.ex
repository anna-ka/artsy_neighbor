defmodule ArtsyNeighborWeb.Router do
  use ArtsyNeighborWeb, :router

  import ArtsyNeighborWeb.UserAuth

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    # The visitor's IP, for the rate limits (kept in the session too).
    plug ArtsyNeighborWeb.Plugs.ClientIp
    plug :fetch_live_flash
    plug :put_root_layout, html: {ArtsyNeighborWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :fetch_current_scope_for_user
    # plug :spy
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  def spy(conn, _opts) do
    greeting = ~w(Hi Howdy Hello) |> Enum.random()

    conn = assign(conn, :greeting, greeting)

    IO.inspect(conn)

    conn
  end

  scope "/", ArtsyNeighborWeb do
    pipe_through :browser

    # generated
    # live "/products", ProductLive.Index, :index
    # live "/products/new", ProductLive.Form, :new
    # live "/products/:id", ProductLive.Show, :show
    # live "/products/:id/edit", ProductLive.Form, :edit

    get "/contactus", ContactusController, :contactus

    live_session :public,
      on_mount: [
        {ArtsyNeighborWeb.UserAuth, :mount_current_scope},
        {ArtsyNeighborWeb.UserAuth, :load_unread_badge},
        {ArtsyNeighborWeb.UserAuth, :load_pending_reviews},
        {ArtsyNeighborWeb.UserAuth, :load_categories}
      ] do
      live "/", HomeLive
      live "/products", ProductLive.Index
      live "/products/:id", ProductLive.Show

      live "/artists", ArtistLive.Index
      # One artist page with four tabs, each with its own address.
      live "/artists/:id", ArtistLive.Show, :works
      live "/artists/:id/store", ArtistLive.Show, :shop
      live "/artists/:id/commissions", ArtistLive.Show, :commissions
      live "/artists/:id/contact", ArtistLive.Show, :contact
      live "/artists/:id/reviews", ArtistLive.Show, :reviews

      live "/categories", CategoryLive.Index, :index
      live "/categories/:id", CategoryLive.Show, :show

      live "/offer-art", OfferArtLive
    end
  end

  # Vendor (artist) pages — authenticated artists only
  scope "/", ArtsyNeighborWeb do
    pipe_through [:browser, :require_authenticated_user, :require_vendor_user]

    live_session :require_vendor,
      on_mount: [
        {ArtsyNeighborWeb.UserAuth, :mount_current_scope},
        {ArtsyNeighborWeb.UserAuth, :require_authenticated},
        {ArtsyNeighborWeb.UserAuth, :require_vendor},
        {ArtsyNeighborWeb.UserAuth, :load_unread_badge},
        {ArtsyNeighborWeb.UserAuth, :load_pending_reviews},
        {ArtsyNeighborWeb.UserAuth, :load_categories}
      ] do
      live "/vendor", VendorLive.Dashboard
      live "/vendor/profile/edit", VendorLive.Profile.Form, :edit
      live "/vendor/orders/:id/review/buyer", ReviewLive.OfBuyerStep
      live "/vendor/orders/:id", VendorLive.OrdersShow
      live "/vendor/orders", VendorLive.OrdersIndex

      live "/vendor/products/new", VendorLive.ProductForm, :new
      live "/vendor/products/:id/edit", VendorLive.ProductForm, :edit
      live "/vendor/collections/new", VendorLive.CollectionForm, :new
      live "/vendor/collections/:id/edit", VendorLive.CollectionForm, :edit
    end
  end

  # scope for admin panels
  scope "/", ArtsyNeighborWeb do
    pipe_through [:browser, :require_authenticated_user, :require_admin_user]

    live_session :require_admin,
      on_mount: [
        {ArtsyNeighborWeb.UserAuth, :mount_current_scope},
        {ArtsyNeighborWeb.UserAuth, :require_authenticated},
        {ArtsyNeighborWeb.UserAuth, :require_admin},
        {ArtsyNeighborWeb.UserAuth, :load_unread_badge},
        {ArtsyNeighborWeb.UserAuth, :load_pending_reviews},
        {ArtsyNeighborWeb.UserAuth, :load_categories}
      ] do
      live "/admin", AdminLive.Dashboard

      live "/admin/artists", AdminArtistLive.Index
      live "/admin/artists/new", AdminArtistLive.Form, :new
      live "/admin/artists/:id/edit", AdminArtistLive.Form, :edit

      live "/admin/products", AdminProductLive.Index, :index
      live "/admin/products/new", AdminProductLive.Form, :new
      live "/admin/products/:id", AdminProductLive.Show, :show
      live "/admin/products/:id/edit", AdminProductLive.Form, :edit

      live "/admin/categories", AdminCategoryLive.Index, :index
      live "/admin/categories/new", AdminCategoryLive.Form, :new
      live "/admin/categories/:id", AdminCategoryLive.Show, :show
      live "/admin/categories/:id/edit", AdminCategoryLive.Form, :edit
    end
  end

  # Other scopes may use custom stacks.
  # scope "/api", ArtsyNeighborWeb do
  #   pipe_through :api
  # end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:artsy_neighbor, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: ArtsyNeighborWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end

    # The style guide page (docs/plans/2026-10-15-theme-and-components.md,
    # Phase B). Same on_mount hooks as the public pages, so it renders
    # inside the real page frame.
    scope "/dev", ArtsyNeighborWeb do
      pipe_through :browser

      live_session :dev_styleguide,
        on_mount: [
          {ArtsyNeighborWeb.UserAuth, :mount_current_scope},
          {ArtsyNeighborWeb.UserAuth, :load_unread_badge},
          {ArtsyNeighborWeb.UserAuth, :load_pending_reviews},
          {ArtsyNeighborWeb.UserAuth, :load_categories}
        ] do
        live "/styleguide", DevLive.Styleguide
      end
    end
  end

  ## Authenticated user routes

  scope "/", ArtsyNeighborWeb do
    pipe_through [:browser, :require_authenticated_user]

    live_session :require_authenticated_user,
      on_mount: [
        {ArtsyNeighborWeb.UserAuth, :mount_current_scope},
        {ArtsyNeighborWeb.UserAuth, :require_authenticated},
        {ArtsyNeighborWeb.UserAuth, :load_unread_badge},
        {ArtsyNeighborWeb.UserAuth, :load_pending_reviews},
        {ArtsyNeighborWeb.UserAuth, :load_categories}
      ] do
      live "/account", UserLive.Account
      live "/users/settings", UserLive.Settings, :edit
      live "/users/settings/confirm-email/:token", UserLive.Settings, :confirm_email

      live "/messages", ConversationLive.Index
      live "/messages/:id", ConversationLive.Show, :show

      live "/orders/:id/complete-purchase/:token", OrderLive.Complete

      live "/orders/:id/review/vendor", ReviewLive.OfVendorStep
      live "/orders/:id/review/products", ReviewLive.OfProductsStep
      live "/orders/:id", OrderLive.Detail
      live "/orders", OrderLive.Index

      live "/vendor/profile/new", VendorLive.Profile.Form, :new
      # Outside the vendor session: its guards send a removed artist here.
      live "/vendor/removed", VendorLive.Removed

      live "/flag/:subject_type/:subject_id", FlagLive.New
    end

    post "/users/update-password", UserSessionController, :update_password
  end

  scope "/", ArtsyNeighborWeb do
    pipe_through [:browser]

    live_session :current_user,
      on_mount: [
        {ArtsyNeighborWeb.UserAuth, :mount_current_scope},
        {ArtsyNeighborWeb.UserAuth, :load_categories}
      ] do
      live "/users/register", UserLive.Registration, :new
      live "/users/log-in", UserLive.Login, :new
      live "/users/log-in/:token", UserLive.Confirmation, :new
    end

    post "/users/log-in", UserSessionController, :create
    delete "/users/log-out", UserSessionController, :delete
  end
end
