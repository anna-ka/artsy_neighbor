defmodule ArtsyNeighborWeb.UserLive.Settings do
  use ArtsyNeighborWeb, :live_view

  on_mount {ArtsyNeighborWeb.UserAuth, :require_sudo_mode}

  alias ArtsyNeighbor.Accounts
  alias ArtsyNeighbor.RateLimit
  alias ArtsyNeighborWeb.UnexpectedEvent

  import ArtsyNeighborWeb.Params, only: [form_fields: 1]

  @impl true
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
      <div class="text-center">
        <.header>
          Account Settings
          <:subtitle>Manage your account email address and password settings</:subtitle>
        </.header>
      </div>

      <.form for={@email_form} id="email_form" phx-submit="update_email" phx-change="validate_email">
        <.input
          field={@email_form[:email]}
          type="email"
          label="Email"
          autocomplete="username"
          required
        />
        <.button variant="main" phx-disable-with="Changing...">Change Email</.button>
      </.form>

      <div class="divider" />

      <.form
        for={@password_form}
        id="password_form"
        action={~p"/users/update-password"}
        method="post"
        phx-change="validate_password"
        phx-submit="update_password"
        phx-trigger-action={@trigger_submit}
      >
        <input
          name={@password_form[:email].name}
          type="hidden"
          id="hidden_user_email"
          autocomplete="username"
          value={@current_email}
        />
        <.input
          field={@password_form[:password]}
          type="password"
          label="New password"
          autocomplete="new-password"
          required
        />
        <.input
          field={@password_form[:password_confirmation]}
          type="password"
          label="Confirm new password"
          autocomplete="new-password"
        />
        <.button variant="main" phx-disable-with="Saving...">
          Save Password
        </.button>
      </.form>
    </Layouts.artsy_main>
    """
  end

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    socket =
      case Accounts.update_user_email(socket.assigns.current_scope.user, token) do
        {:ok, _user} ->
          put_flash(socket, :info, "Email changed successfully.")

        {:error, _} ->
          put_flash(socket, :error, "Email change link is invalid or it has expired.")
      end

    {:ok, push_navigate(socket, to: ~p"/users/settings")}
  end

  def mount(_params, _session, socket) do
    user = socket.assigns.current_scope.user
    email_changeset = Accounts.change_user_email(user, %{}, validate_unique: false)
    password_changeset = Accounts.change_user_password(user, %{}, hash_password: false)

    socket =
      socket
      |> assign(:current_email, user.email)
      |> assign(:email_form, to_form(email_changeset))
      |> assign(:password_form, to_form(password_changeset))
      |> assign(:trigger_submit, false)

    {:ok, socket}
  end

  @impl true
  # The form's fields always come as a map; anything else (only a
  # hand-made event) falls through to the catch-all below.
  def handle_event("validate_email", %{"user" => user_params}, socket)
      when is_map(user_params) do
    user_params = form_fields(user_params)

    email_form =
      socket.assigns.current_scope.user
      |> Accounts.change_user_email(user_params, validate_unique: false)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, email_form: email_form)}
  end

  def handle_event("update_email", %{"user" => user_params}, socket) when is_map(user_params) do
    user_params = form_fields(user_params)
    user = socket.assigns.current_scope.user
    true = Accounts.sudo_mode?(user)

    case Accounts.change_user_email(user, user_params) do
      %{valid?: true} = changeset ->
        send_email_change_link(socket, user, changeset)

      changeset ->
        {:noreply, assign(socket, :email_form, to_form(changeset, action: :insert))}
    end
  end

  def handle_event("validate_password", %{"user" => user_params}, socket)
      when is_map(user_params) do
    user_params = form_fields(user_params)

    password_form =
      socket.assigns.current_scope.user
      |> Accounts.change_user_password(user_params, hash_password: false)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, password_form: password_form)}
  end

  def handle_event("update_password", %{"user" => user_params}, socket)
      when is_map(user_params) do
    user_params = form_fields(user_params)
    user = socket.assigns.current_scope.user
    true = Accounts.sudo_mode?(user)

    case Accounts.change_user_password(user, user_params) do
      %{valid?: true} = changeset ->
        {:noreply, assign(socket, trigger_submit: true, password_form: to_form(changeset))}

      changeset ->
        {:noreply, assign(socket, password_form: to_form(changeset, action: :insert))}
    end
  end

  # Any other event, or one of the above with its fields missing or not
  # a map (only a hand-made event can be like that), is logged and
  # ignored instead of crashing the page. Logs only the event's name.
  def handle_event(event, _params, socket) do
    UnexpectedEvent.reply(socket, __MODULE__, event)
  end

  # In tests, Swoosh's test mailer sends each email to the sending
  # process as an `{:email, ...}` message; this page sends one when the
  # email address is changed, and used to crash on it (the red
  # FunctionClauseError in the test output). The real mailer never
  # sends it. (The inbox badge messages are handled by the clauses
  # every page gets, see `ArtsyNeighborWeb.live_view/0`.)
  @impl true
  def handle_info({:email, _email}, socket), do: {:noreply, socket}

  # Limited per user (RateLimit, :email_change): each try sends an email
  # to whatever address was typed. Only emails actually sent count, so
  # failed sends don't end in "you've asked for several emails".
  defp send_email_change_link(socket, user, changeset) do
    case RateLimit.check_without_counting(:email_change, user: user.id) do
      :ok ->
        confirm_url = fn token -> url(~p"/users/settings/confirm-email/#{token}") end

        sent =
          Accounts.deliver_user_update_email_instructions(
            Ecto.Changeset.apply_action!(changeset, :insert),
            user.email,
            confirm_url
          )

        case sent do
          {:ok, _email} ->
            RateLimit.record(:email_change, user: user.id)
            info = "A link to confirm your email change has been sent to the new address."
            {:noreply, put_flash(socket, :info, info)}

          {:error, _reason} ->
            # The address only changes when the link is used, so it
            # hasn't changed; Accounts has already deleted the token.
            error =
              "We couldn't send the email to confirm the new address, " <>
                "so your email address was not changed. Please try again later."

            {:noreply, put_flash(socket, :error, error)}
        end

      {:error, {:rate_limited, ms_left}} ->
        error =
          "You've asked for several confirmation emails in a short while. " <>
            "Please try again #{RateLimit.try_again_text(ms_left)}."

        {:noreply, put_flash(socket, :error, error)}
    end
  end
end
