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

        <.form
          :let={f}
          for={@form}
          id="login_form_magic"
          action={~p"/users/log-in"}
          phx-submit="submit_magic"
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
          for={@form}
          id="login_form_password"
          action={~p"/users/log-in"}
          phx-submit="submit_password"
          phx-trigger-action={@trigger_submit}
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
            field={@form[:password]}
            type="password"
            label="Password"
            autocomplete="current-password"
          />
          <.button variant="main" class="w-full" name={@form[:remember_me].name} value="true">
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

    form = to_form(%{"email" => email}, as: "user")

    {:ok,
     assign(socket,
       form: form,
       trigger_submit: false,
       # For the limit on log-in emails per IP (see send_login_link/2).
       client_ip: ClientIp.from_session(session)
     )}
  end

  @impl true
  def handle_event("submit_password", _params, socket) do
    {:noreply, assign(socket, :trigger_submit, true)}
  end

  # The form's fields always come as a map, with the email as text;
  # anything else (only a hand-made event) gets "Something went wrong".
  # Null characters are taken out (see Params.form_fields/1): Postgres
  # refuses them, and looking the email up would crash.
  def handle_event("submit_magic", %{"user" => user_params}, socket) when is_map(user_params) do
    case form_fields(user_params) do
      %{"email" => email} when is_binary(email) ->
        send_login_link(socket, email)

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
