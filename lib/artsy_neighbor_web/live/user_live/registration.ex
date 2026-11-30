defmodule ArtsyNeighborWeb.UserLive.Registration do
  use ArtsyNeighborWeb, :live_view

  alias ArtsyNeighborWeb.UnexpectedEvent

  import ArtsyNeighborWeb.Params, only: [form_fields: 1]

  alias ArtsyNeighbor.Accounts
  alias ArtsyNeighbor.Accounts.User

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

  def mount(_params, _session, socket) do
    # changeset = Accounts.change_user_email(%User{}, %{}, validate_unique: false)
    changeset = Accounts.change_user_registration(%User{}, %{})

    {:ok, assign_form(socket, changeset), temporary_assigns: [form: nil]}
  end

  @impl true
  # The form's fields always come as a map; anything else (only a
  # hand-made event) falls through to the catch-all below.
  def handle_event("save", %{"user" => user_params}, socket) when is_map(user_params) do
    case Accounts.register_user(form_fields(user_params)) do
      {:ok, user} ->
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

  defp assign_form(socket, %Ecto.Changeset{} = changeset) do
    form = to_form(changeset, as: "user")
    assign(socket, form: form)
  end
end
