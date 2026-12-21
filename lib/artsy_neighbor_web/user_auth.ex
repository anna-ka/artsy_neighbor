defmodule ArtsyNeighborWeb.UserAuth do
  use ArtsyNeighborWeb, :verified_routes

  import Plug.Conn
  import Phoenix.Controller

  alias ArtsyNeighbor.Accounts
  alias ArtsyNeighbor.Accounts.Scope
  alias ArtsyNeighbor.Categories
  alias ArtsyNeighbor.Conversations

  # Make the remember me cookie valid for 14 days. This should match
  # the session validity setting in UserToken.
  @max_cookie_age_in_days 14
  @remember_me_cookie "_artsy_neighbor_web_user_remember_me"
  @remember_me_options [
    sign: true,
    max_age: @max_cookie_age_in_days * 24 * 60 * 60,
    same_site: "Lax"
  ]

  # How old the session token should be before a new one is issued. When a request is made
  # with a session token older than this value, then a new session token will be created
  # and the session and remember-me cookies (if set) will be updated with the new token.
  # Lowering this value will result in more tokens being created by active users. Increasing
  # it will result in less time before a session token expires for a user to get issued a new
  # token. This can be set to a value greater than `@max_cookie_age_in_days` to disable
  # the reissuing of tokens completely.
  @session_reissue_age_in_days 7

  @doc """
  Logs the user in.

  Redirects to the session's `:user_return_to` path
  or falls back to the `signed_in_path/1`.
  """
  def log_in_user(conn, user, params \\ %{}) do
    user_return_to = get_session(conn, :user_return_to)

    conn
    |> create_or_extend_session(user, params)
    |> redirect(to: user_return_to || signed_in_path(conn))
  end

  @doc """
  Logs the user out.

  It clears all session data for safety. See renew_session.
  """
  def log_out_user(conn) do
    user_token = get_session(conn, :user_token)
    user_token && Accounts.delete_user_session_token(user_token)

    if live_socket_id = get_session(conn, :live_socket_id) do
      ArtsyNeighborWeb.Endpoint.broadcast(live_socket_id, "disconnect", %{})
    end

    conn
    |> renew_session(nil)
    |> delete_resp_cookie(@remember_me_cookie)
    |> redirect(to: ~p"/")
  end

  @doc """
  Authenticates the user by looking into the session and remember me token.

  Will reissue the session token if it is older than the configured age.
  """
  def fetch_current_scope_for_user(conn, _opts) do
    with {token, conn} <- ensure_user_token(conn),
         {user, token_inserted_at} <- Accounts.get_user_by_session_token(token) do
      conn
      |> assign(:current_scope, Scope.for_user(user))
      |> maybe_reissue_user_session_token(user, token_inserted_at)
    else
      nil -> assign(conn, :current_scope, Scope.for_user(nil))
    end
  end

  defp ensure_user_token(conn) do
    if token = get_session(conn, :user_token) do
      {token, conn}
    else
      conn = fetch_cookies(conn, signed: [@remember_me_cookie])

      if token = conn.cookies[@remember_me_cookie] do
        {token, conn |> put_token_in_session(token) |> put_session(:user_remember_me, true)}
      else
        nil
      end
    end
  end

  # Reissue the session token if it is older than the configured reissue age.
  defp maybe_reissue_user_session_token(conn, user, token_inserted_at) do
    token_age = DateTime.diff(DateTime.utc_now(:second), token_inserted_at, :day)

    if token_age >= @session_reissue_age_in_days do
      create_or_extend_session(conn, user, %{})
    else
      conn
    end
  end

  # This function is the one responsible for creating session tokens
  # and storing them safely in the session and cookies. It may be called
  # either when logging in, during sudo mode, or to renew a session which
  # will soon expire.
  #
  # When the session is created, rather than extended, the renew_session
  # function will clear the session to avoid fixation attacks. See the
  # renew_session function to customize this behaviour.
  defp create_or_extend_session(conn, user, params) do
    token = Accounts.generate_user_session_token(user)
    remember_me = get_session(conn, :user_remember_me)

    conn
    |> renew_session(user)
    |> put_token_in_session(token)
    |> maybe_write_remember_me_cookie(token, params, remember_me)
  end

  # Do not renew session if the user is already logged in
  # to prevent CSRF errors or data being lost in tabs that are still open
  defp renew_session(conn, user) when conn.assigns.current_scope.user.id == user.id do
    conn
  end

  # This function renews the session ID and erases the whole
  # session to avoid fixation attacks. If there is any data
  # in the session you may want to preserve after log in/log out,
  # you must explicitly fetch the session data before clearing
  # and then immediately set it after clearing, for example:
  #
  #     defp renew_session(conn, _user) do
  #       delete_csrf_token()
  #       preferred_locale = get_session(conn, :preferred_locale)
  #
  #       conn
  #       |> configure_session(renew: true)
  #       |> clear_session()
  #       |> put_session(:preferred_locale, preferred_locale)
  #     end
  #
  defp renew_session(conn, _user) do
    delete_csrf_token()

    conn
    |> configure_session(renew: true)
    |> clear_session()
  end

  defp maybe_write_remember_me_cookie(conn, token, %{"remember_me" => "true"}, _),
    do: write_remember_me_cookie(conn, token)

  defp maybe_write_remember_me_cookie(conn, token, _params, true),
    do: write_remember_me_cookie(conn, token)

  defp maybe_write_remember_me_cookie(conn, _token, _params, _), do: conn

  defp write_remember_me_cookie(conn, token) do
    conn
    |> put_session(:user_remember_me, true)
    |> put_resp_cookie(@remember_me_cookie, token, @remember_me_options)
  end

  defp put_token_in_session(conn, token) do
    conn
    |> put_session(:user_token, token)
    |> put_session(:live_socket_id, user_session_topic(token))
  end

  @doc """
  Disconnects existing sockets for the given tokens.
  """
  def disconnect_sessions(tokens) do
    Enum.each(tokens, fn %{token: token} ->
      ArtsyNeighborWeb.Endpoint.broadcast(user_session_topic(token), "disconnect", %{})
    end)
  end

  defp user_session_topic(token), do: "users_sessions:#{Base.url_encode64(token)}"

  @doc """
  Handles mounting and authenticating the current_scope in LiveViews.

  ## `on_mount` arguments

    * `:mount_current_scope` - Assigns current_scope
      to socket assigns based on user_token, or nil if
      there's no user_token or no matching user.

    * `:require_authenticated` - Authenticates the user from the session,
      and assigns the current_scope to socket assigns based
      on user_token.
      Redirects to login page if there's no logged user.

    * `:load_unread_badge` - Sets has_unread_messages (the header's red
      dot) from a DB query on page load, subscribes to the user's inbox
      topic and attaches a hook that keeps the dot up to date (see "The
      header's red dot" below).

  ## Examples

  Use the `on_mount` lifecycle macro in LiveViews to mount or authenticate
  the `current_scope`:

      defmodule ArtsyNeighborWeb.PageLive do
        use ArtsyNeighborWeb, :live_view

        on_mount {ArtsyNeighborWeb.UserAuth, :mount_current_scope}
        ...
      end

  Or use the `live_session` of your router to invoke the on_mount callback:

      live_session :authenticated, on_mount: [{ArtsyNeighborWeb.UserAuth, :require_authenticated}] do
        live "/profile", ProfileLive, :index
      end
  """
  def on_mount(:mount_current_scope, _params, session, socket) do
    {:cont, mount_current_scope(socket, session)}
  end

  def on_mount(:require_authenticated, _params, session, socket) do
    socket = mount_current_scope(socket, session)

    if socket.assigns.current_scope && socket.assigns.current_scope.user do
      {:cont, socket}
    else
      socket =
        socket
        |> Phoenix.LiveView.put_flash(:error, "You must log in to access this page.")
        |> Phoenix.LiveView.redirect(to: ~p"/users/log-in")

      {:halt, socket}
    end
  end

  def on_mount(:require_admin, _params, _session, socket) do
    if socket.assigns.current_scope && socket.assigns.current_scope.admin do
      {:cont, socket}
    else
      socket =
        socket
        |> Phoenix.LiveView.put_flash(
          :error,
          "You must be logged in as an administrator to access this page."
        )
        |> Phoenix.LiveView.redirect(to: ~p"/")

      {:halt, socket}
    end
  end

  # A vendor whose profile has been removed from the site goes to
  # /vendor/removed instead (see removed_artist?/1).
  def on_mount(:require_vendor, _params, _session, socket) do
    scope = socket.assigns.current_scope

    if removed_artist?(scope) do
      {:halt, Phoenix.LiveView.redirect(socket, to: ~p"/vendor/removed")}
    else
      require_vendor_scope(socket, scope)
    end
  end

  def on_mount(:load_categories, _params, _session, socket) do
    {:cont,
     Phoenix.Component.assign_new(socket, :nav_categories, fn ->
       Categories.list_categories_ordered_by_time()
     end)}
  end

  def on_mount(:load_pending_reviews, _params, _session, socket) do
    current_scope = socket.assigns.current_scope

    {as_buyer, as_vendor} =
      if is_nil(current_scope) || is_nil(current_scope.user) do
        {0, 0}
      else
        user_id = current_scope.user.id
        buyer = ArtsyNeighbor.Reviews.pending_reviews_of_vendor_count(user_id)

        # A removed artist can't write reviews of buyers any more
        # (Reviews.create_buyer_review/3), so nothing is waiting for them.
        vendor =
          if current_scope.artist && not removed_artist?(current_scope),
            do: ArtsyNeighbor.Reviews.pending_reviews_of_buyer_count(user_id),
            else: 0

        {buyer, vendor}
      end

    socket =
      socket
      |> Phoenix.Component.assign(:pending_reviews_as_buyer, as_buyer)
      |> Phoenix.Component.assign(:pending_reviews_as_vendor, as_vendor)

    {:cont, socket}
  end

  def on_mount(:load_unread_badge, _params, _session, socket) do
    current_scope = socket.assigns.current_scope

    # Not logged in — current_scope is nil for unauthenticated users on public pages.
    if is_nil(current_scope) || is_nil(current_scope.user) do
      {:cont, Phoenix.Component.assign(socket, :has_unread_messages, false)}
    else
      # Ask the database once for the dot on page load.
      socket = assign_has_unread_messages(socket)

      # Then keep it up to date while the page is open: listen to the
      # user's inbox topic, and handle its messages in a hook that runs
      # before the page's own handle_info (unread_badge_hook/2).
      if Phoenix.LiveView.connected?(socket) do
        Conversations.subscribe_to_user_conversations(current_scope.user.id)
      end

      socket =
        Phoenix.LiveView.attach_hook(socket, :unread_badge, :handle_info, fn message, socket ->
          unread_badge_hook(message, socket)
        end)

      {:cont, socket}
    end
  end

  def on_mount(:require_sudo_mode, _params, session, socket) do
    socket = mount_current_scope(socket, session)

    if Accounts.sudo_mode?(socket.assigns.current_scope.user, -10) do
      {:cont, socket}
    else
      socket =
        socket
        |> Phoenix.LiveView.put_flash(:error, "You must re-authenticate to access this page.")
        |> Phoenix.LiveView.redirect(to: ~p"/users/log-in")

      {:halt, socket}
    end
  end

  # The rest of on_mount(:require_vendor): the user must have an artist
  # profile; without one they are sent to make it.
  defp require_vendor_scope(socket, scope) do
    if scope && scope.artist do
      {:cont, socket}
    else
      socket =
        socket
        |> Phoenix.LiveView.put_flash(
          :error,
          "You must be logged in as an artist (vendor) to access this page."
        )
        |> Phoenix.LiveView.redirect(to: ~p"/vendor/profile/new")

      {:halt, socket}
    end
  end

  # True if the scope's user has an artist profile that has been removed
  # from the site (Artists.soft_delete_artist/1). Such a user can't use
  # the /vendor pages, only see /vendor/removed; the rest of the site
  # works for them as for any user. (A profile the artist hid
  # themselves, :inactive, still has its /vendor pages.)
  defp removed_artist?(%Scope{artist: %{status: :removed}}), do: true
  defp removed_artist?(_scope), do: false

  # ── The header's red dot (:load_unread_badge) ───────────────────────
  #
  # The dot is @has_unread_messages. The database decides it
  # (Conversations.has_unread_conversations?/2); the messages below only
  # say when to change it or ask again.
  #
  # A handle_info hook answers {:cont, socket} to pass a message on to
  # the page's own handle_info, or {:halt, socket} to stop it here. The
  # page redraws either way. The inbox messages are halted, so pages
  # don't need handle_info clauses for them, except on the inbox page
  # (ConversationLive.Index), which uses them for its per-conversation
  # dots. Every other message is passed on untouched.

  # Someone else posted in one of the user's conversations.
  defp unread_badge_hook({:conversation_updated, event}, socket) do
    socket =
      if viewing_conversation?(socket, event.conversation_id) do
        # Seen at once: mark it read. That sends :marked_read, which
        # checks the dot again below.
        Conversations.mark_conversation_read(
          socket.assigns.conversation,
          socket.assigns.current_role,
          socket.assigns.current_scope.user.id
        )

        socket
      else
        Phoenix.Component.assign(socket, :has_unread_messages, true)
      end

    halt_unless_inbox(socket)
  end

  # The user opened a conversation (perhaps in another tab): ask the
  # database whether any unread remain.
  defp unread_badge_hook({:marked_read, _conversation_id}, socket) do
    socket
    |> assign_has_unread_messages()
    |> halt_unless_inbox()
  end

  # A buyer started a conversation with this vendor. Nothing for the
  # dot (no message yet); the inbox page adds it to its list.
  defp unread_badge_hook({:new_conversation, _conversation}, socket) do
    halt_unless_inbox(socket)
  end

  defp unread_badge_hook(_other_message, socket) do
    {:cont, socket}
  end

  defp assign_has_unread_messages(socket) do
    scope = socket.assigns.current_scope
    artist_id = if scope.artist, do: scope.artist.id, else: nil
    has_unread = Conversations.has_unread_conversations?(scope.user.id, artist_id)
    Phoenix.Component.assign(socket, :has_unread_messages, has_unread)
  end

  # Is this page the conversation the event belongs to?
  defp viewing_conversation?(socket, conversation_id) do
    socket.view == ArtsyNeighborWeb.ConversationLive.Show and
      Map.has_key?(socket.assigns, :conversation) and
      socket.assigns.conversation.id == conversation_id
  end

  defp halt_unless_inbox(socket) do
    if socket.view == ArtsyNeighborWeb.ConversationLive.Index do
      {:cont, socket}
    else
      {:halt, socket}
    end
  end

  defp mount_current_scope(socket, session) do
    Phoenix.Component.assign_new(socket, :current_scope, fn ->
      {user, _} =
        if user_token = session["user_token"] do
          Accounts.get_user_by_session_token(user_token)
        end || {nil, nil}

      Scope.for_user(user)
    end)
  end

  @doc "Returns the path to redirect to after log in."
  # the user was already logged in, redirect to settings
  def signed_in_path(%Plug.Conn{assigns: %{current_scope: %Scope{user: %Accounts.User{}}}}) do
    ~p"/users/settings"
  end

  def signed_in_path(_), do: ~p"/"

  @doc """
  Plug for routes that require the user to be authenticated.
  """
  def require_authenticated_user(conn, _opts) do
    if conn.assigns.current_scope && conn.assigns.current_scope.user do
      conn
    else
      conn
      |> put_flash(:error, must_log_in_message(conn.request_path))
      |> maybe_store_return_to()
      |> redirect(to: ~p"/users/log-in")
      |> halt()
    end
  end

  # The link in the email-change email needs the person logged in (in
  # this browser), with the address they are changing from. Without a
  # word about that, the plain message read as if the link was broken.
  # After logging in they come back to the link (maybe_store_return_to),
  # and the change goes through.
  defp must_log_in_message("/users/settings/confirm-email/" <> _token) do
    "To finish changing your email address, please log in first, " <>
      "with your current address (the one you are changing from)."
  end

  defp must_log_in_message(_path), do: "You must log in to access this page."

  @doc """
  Plug for routes that require an administrator to be authenticated.
  """
  def require_admin_user(conn, _opts) do
    if conn.assigns.current_scope &&
         conn.assigns.current_scope.user &&
         conn.assigns.current_scope.admin do
      conn
    else
      conn
      |> put_flash(:error, "You must be logged in as an administrator in to access this page.")
      |> redirect(to: ~p"/")
      |> halt()
    end
  end

  @doc """
  Plug for routes that require a logged-in artist (vendor). A user with
  no artist profile is sent to make one; one whose profile has been
  removed from the site is sent to /vendor/removed.
  """
  def require_vendor_user(conn, _opts) do
    scope = conn.assigns.current_scope

    cond do
      removed_artist?(scope) ->
        conn
        |> redirect(to: ~p"/vendor/removed")
        |> halt()

      scope && scope.user && scope.artist ->
        conn

      true ->
        conn
        |> put_flash(
          :error,
          "You must be logged in as an artist (vendor) in to access this page."
        )
        |> redirect(to: ~p"/vendor/profile/new")
        |> halt()
    end
  end

  defp maybe_store_return_to(%{method: "GET"} = conn) do
    put_session(conn, :user_return_to, current_path(conn))
  end

  defp maybe_store_return_to(conn), do: conn
end
