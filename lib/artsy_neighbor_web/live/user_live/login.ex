defmodule ArtsyNeighborWeb.UserLive.Login do
  use ArtsyNeighborWeb, :live_view

  alias ArtsyNeighbor.Accounts
  alias ArtsyNeighbor.RateLimit
  alias ArtsyNeighborWeb.Plugs.ClientIp
  alias ArtsyNeighborWeb.UnexpectedEvent

  import ArtsyNeighborWeb.Params, only: [form_fields: 1]

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.artsy_main flash={@flash} nav_categories={@nav_categories} current_scope={@current_scope}>
      <div class="mx-auto max-w-sm space-y-4">
        <div class="text-center">
          <.header>
            <p>Log in</p>
            <:subtitle>
              <%= if @current_scope do %>
                You need to reauthenticate to perform sensitive actions on your account.
              <% else %>
                Don't have an account? <.link
                  navigate={~p"/users/register"}
                  class="font-semibold text-brand hover:underline"
                  phx-no-format
                >Sign up</.link> for an account now.
              <% end %>
            </:subtitle>
          </.header>
        </div>

        <div :if={local_mail_adapter?()} class="alert alert-info">
          <.icon name="hero-information-circle" class="size-6 shrink-0" />
          <div>
            <p>You are running the local mail adapter.</p>
            <p>
              To see sent emails, visit <.link href="/dev/mailbox" class="underline">the mailbox page</.link>.
            </p>
          </div>
        </div>

        <%!-- novalidate on both forms: the page checks the email itself
             (email_problem/1), so the message under the box can say
             what to type, instead of the browser's small bubble. --%>
        <.form
          :let={f}
          for={@magic_form}
          id="login_form_magic"
          action={~p"/users/log-in"}
          phx-submit="submit_magic"
          novalidate
        >
          <.input
            readonly={!!@current_scope}
            field={f[:email]}
            type="email"
            label="Email"
            autocomplete="email"
            required
            phx-mounted={JS.focus()}
          />
          <.button variant="main" class="w-full">
            Log in with email <span aria-hidden="true">→</span>
          </.button>
        </.form>

        <div class="divider">or</div>

        <.form
          :let={f}
          for={@password_form}
          id="login_form_password"
          action={~p"/users/log-in"}
          phx-submit="submit_password"
          phx-trigger-action={@trigger_submit}
          novalidate
        >
          <.input
            readonly={!!@current_scope}
            field={f[:email]}
            type="email"
            label="Email"
            autocomplete="email"
            required
          />
          <.input
            field={f[:password]}
            type="password"
            label="Password"
            autocomplete="current-password"
          />
          <.button variant="main" class="w-full" name={f[:remember_me].name} value="true">
            Log in and stay logged in <span aria-hidden="true">→</span>
          </.button>
          <.button class="w-full mt-2">
            Log in only this time
          </.button>
        </.form>
      </div>
    </Layouts.artsy_main>
    """
  end

  @impl true
  def mount(_params, session, socket) do
    email =
      Phoenix.Flash.get(socket.assigns.flash, :email) ||
        get_in(socket.assigns, [:current_scope, Access.key(:user), Access.key(:email)])

    # Two forms with the same field, kept apart so a message about the
    # email shows only under the box of the form that was sent.
    form = to_form(%{"email" => email}, as: "user")

    {:ok,
     assign(socket,
       magic_form: form,
       password_form: form,
       trigger_submit: false,
       # For the limit on log-in emails per IP (see send_login_link/2).
       client_ip: ClientIp.from_session(session)
     )}
  end

  # The password is checked by UserSessionController after the form is
  # sent to it (phx-trigger-action); this only checks the email first.
  @impl true
  def handle_event("submit_password", %{"user" => user_params}, socket)
      when is_map(user_params) do
    case form_fields(user_params) do
      %{"email" => email} when is_binary(email) ->
        case email_problem(email) do
          # An earlier message about the email isn't cleared here: the
          # form is now posted to the controller and the page reloads.
          # Replacing the form now could empty the password box before
          # the browser sends it.
          nil ->
            {:noreply, assign(socket, :trigger_submit, true)}

          problem ->
            # Only the email goes back into the form, never the password.
            {:noreply, assign(socket, :password_form, form_with_email_error(email, problem))}
        end

      _no_email ->
        UnexpectedEvent.reply(socket, __MODULE__, "submit_password")
    end
  end

  # The form's fields always come as a map, with the email as text;
  # anything else (only a hand-made event) gets "Something went wrong".
  # Null characters are taken out (see Params.form_fields/1): Postgres
  # refuses them, and looking the email up would crash.
  def handle_event("submit_magic", %{"user" => user_params}, socket) when is_map(user_params) do
    case form_fields(user_params) do
      %{"email" => email} when is_binary(email) ->
        case email_problem(email) do
          nil ->
            # A fresh form first, so an earlier message about the email
            # doesn't stay under the box if the sending is refused (too
            # many emails asked for, or no IP).
            socket = assign(socket, :magic_form, to_form(%{"email" => email}, as: "user"))
            send_login_link(socket, email)

          problem ->
            {:noreply, assign(socket, :magic_form, form_with_email_error(email, problem))}
        end

      _no_email ->
        UnexpectedEvent.reply(socket, __MODULE__, "submit_magic")
    end
  end

  # Any other event, or one of the above with its fields missing or not
  # a map (only a hand-made event can be like that), is logged and
  # ignored instead of crashing the page. Logs only the event's name.
  def handle_event(event, _params, socket) do
    UnexpectedEvent.reply(socket, __MODULE__, event)
  end

  # What is wrong with the typed email, said so that the person knows
  # what to type, or nil if it looks like an address. People often type
  # their username here (a log-in elsewhere may ask for one), so an
  # entry without "@" gets its own message. This is not a full check of
  # the address: a wrong one just finds no account, as before.
  defp email_problem(email) do
    email = String.trim(email)

    cond do
      email == "" ->
        "Please type your email address."

      not String.contains?(email, "@") ->
        "Please type your email address here, not your username. " <>
          "An email address has an @ in it, like name@example.com."

      true ->
        nil
    end
  end

  # The form again with the typed email and a message under its box.
  # The input shows errors only for a field that was used, which a
  # field in the form's params counts as.
  defp form_with_email_error(email, message) do
    to_form(%{"email" => email}, as: "user", errors: [email: {message, []}])
  end

  # Counted per address and per IP before the address is looked up
  # (RateLimit, :login_link), so a refusal says nothing about whether
  # the account exists. Without the visitor's IP (see
  # ClientIp.from_session/1) nothing is sent: the page asks for a reload.
  #
  # Known and accepted (2026-12-18): the answer comes a little later for
  # an address with an account, because only then is an email handed to
  # Postmark (a fraction of a second). The message is the same, but
  # timing could tell who is registered. Registration already tells
  # that ("has already been taken"), so sending in the background here
  # would hide nothing.
  defp send_login_link(%{assigns: %{client_ip: nil}} = socket, _email) do
    {:noreply, put_flash(socket, :error, ClientIp.reload_message())}
  end

  defp send_login_link(socket, email) do
    case RateLimit.check(:login_link, address: email, ip: socket.assigns.client_ip) do
      :ok ->
        if user = Accounts.get_user_by_email(email) do
          login_url = fn token -> url(~p"/users/log-in/#{token}") end
          Accounts.deliver_login_instructions(user, login_url)
        end

        info =
          "If your email is in our system, you will receive instructions for logging in shortly."

        {:noreply,
         socket
         |> put_flash(:info, info)
         |> push_navigate(to: ~p"/users/log-in")}

      {:error, {:rate_limited, ms_left}} ->
        {:noreply, put_flash(socket, :error, RateLimit.refusal_message(:login_link, ms_left))}
    end
  end

  # The notice about the dev mailbox, only where that page exists: on
  # the laptop, with the local adapter and /dev/mailbox (the router only
  # adds it with :dev_routes). The deployed site sends through Postmark.
  defp local_mail_adapter? do
    local_adapter? =
      Application.get_env(:artsy_neighbor, ArtsyNeighbor.Mailer)[:adapter] ==
        Swoosh.Adapters.Local

    dev_routes? = Application.get_env(:artsy_neighbor, :dev_routes, false)

    local_adapter? and dev_routes?
  end
end
