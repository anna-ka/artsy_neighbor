defmodule ArtsyNeighborWeb.UserLive.Registration do
  use ArtsyNeighborWeb, :live_view

  alias ArtsyNeighborWeb.UnexpectedEvent

  import ArtsyNeighborWeb.Params, only: [form_fields: 1]

  alias ArtsyNeighbor.Accounts
  alias ArtsyNeighbor.Accounts.User
  alias ArtsyNeighbor.RateLimit
  alias ArtsyNeighborWeb.Plugs.ClientIp

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.artsy_main flash={@flash} nav_categories={@nav_categories} current_scope={@current_scope}>
      <div class="mx-auto max-w-sm">
        <div class="text-center">
          <.header>
            Register for an account
            <:subtitle>
              Already registered?
              <.link navigate={~p"/users/log-in"} class="font-semibold text-brand hover:underline">
                Log in
              </.link>
              to your account now.
            </:subtitle>
          </.header>
        </div>

        <.form for={@form} id="registration_form" phx-submit="save" phx-change="validate">
          <.input
            field={@form[:username]}
            type="text"
            label="Username"
            autocomplete="off"
            required
            phx-mounted={JS.focus()}
          />

          <.input
            field={@form[:email]}
            type="email"
            label="Email"
            autocomplete="username"
            required
          />

          <.button phx-disable-with="Creating account..." variant="main" class="w-full">
            Create an account
          </.button>
        </.form>
      </div>
    </Layouts.artsy_main>
    """
  end

  @impl true
  def mount(_params, _session, %{assigns: %{current_scope: %{user: user}}} = socket)
      when not is_nil(user) do
    {:ok, redirect(socket, to: ArtsyNeighborWeb.UserAuth.signed_in_path(socket))}
  end

  def mount(_params, session, socket) do
    # changeset = Accounts.change_user_email(%User{}, %{}, validate_unique: false)
    changeset = Accounts.change_user_registration(%User{}, %{})

    # For the limit on new accounts per IP (see "save").
    socket = assign(socket, :client_ip, ClientIp.from_session(session))

    {:ok, assign_form(socket, changeset), temporary_assigns: [form: nil]}
  end

  @impl true
  # The form's fields always come as a map; anything else (only a
  # hand-made event) falls through to the catch-all below.
  #
  # Only accounts actually made count towards the limit per IP
  # (RateLimit, :registration): a try with a mistake in the form
  # doesn't use it up.
  #
  # Without the visitor's IP (see ClientIp.from_session/1) no account is
  # made: the page asks for a reload.
  def handle_event("save", %{"user" => user_params}, socket) when is_map(user_params) do
    fields = form_fields(user_params)

    case socket.assigns.client_ip do
      nil -> refuse(socket, fields, ClientIp.reload_message())
      ip -> register_if_allowed(socket, fields, ip)
    end
  end

  def handle_event("validate", %{"user" => user_params}, socket) when is_map(user_params) do
    changeset = Accounts.change_user_registration(%User{}, form_fields(user_params))
    {:noreply, assign_form(socket, Map.put(changeset, :action, :validate))}
  end

  # Any other event, or one of the above with its fields missing or not
  # a map (only a hand-made event can be like that), is logged and
  # ignored instead of crashing the page. Logs only the event's name.
  def handle_event(event, _params, socket) do
    UnexpectedEvent.reply(socket, __MODULE__, event)
  end

  defp register_if_allowed(socket, fields, ip) do
    ids = [ip: ip]

    case RateLimit.check_without_counting(:registration, ids) do
      :ok ->
        register(socket, fields, ids)

      {:error, {:rate_limited, ms_left}} ->
        error =
          "Several accounts have been made from this internet connection in a short while. " <>
            "Please try again #{RateLimit.try_again_text(ms_left)}."

        refuse(socket, fields, error)
    end
  end

  # No account made: the message, and the form as it was typed.
  defp refuse(socket, fields, message) do
    changeset = Accounts.change_user_registration(%User{}, fields)

    {:noreply,
     socket
     |> put_flash(:error, message)
     |> assign_form(changeset)}
  end

  defp register(socket, fields, ids) do
    case Accounts.register_user(fields) do
      {:ok, user} ->
        RateLimit.record(:registration, ids)

        # The account exists either way; only the message differs.
        # Sending can fail (on the deployed site it always does until
        # real mail is set up); "Log in with email" sends a new
        # confirmation link to an unconfirmed account later.
        login_url = fn token -> url(~p"/users/log-in/#{token}") end

        socket =
          case Accounts.deliver_login_instructions(user, login_url) do
            {:ok, _email} ->
              put_flash(
                socket,
                :info,
                "An email was sent to #{user.email}, please access it to confirm your account."
              )

            {:error, _reason} ->
              put_flash(
                socket,
                :error,
                "Your account was created, but we couldn't send the email to confirm it. " <>
                  "Please try \"Log in with email\" later to get a new link."
              )
          end

        {:noreply, push_navigate(socket, to: ~p"/users/log-in")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign_form(socket, changeset)}
    end
  end

  defp assign_form(socket, %Ecto.Changeset{} = changeset) do
    form = to_form(changeset, as: "user")
    assign(socket, form: form)
  end
end
