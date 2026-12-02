defmodule ArtsyNeighborWeb.UserSessionController do
  use ArtsyNeighborWeb, :controller

  alias ArtsyNeighbor.Accounts
  alias ArtsyNeighbor.RateLimit
  alias ArtsyNeighborWeb.UserAuth

  def create(conn, %{"_action" => "confirmed"} = params) do
    create(conn, params, "User confirmed successfully.")
  end

  def create(conn, params) do
    create(conn, params, "Welcome back!")
  end

  # magic link login
  defp create(conn, %{"user" => %{"token" => token} = user_params}, info)
       when is_binary(token) do
    case Accounts.login_user_by_magic_link(token) do
      {:ok, {user, tokens_to_disconnect}} ->
        UserAuth.disconnect_sessions(tokens_to_disconnect)

        conn
        |> put_flash(:info, info)
        |> UserAuth.log_in_user(user, user_params)

      _ ->
        conn
        |> put_flash(:error, "The link is invalid or it has expired.")
        |> redirect(to: ~p"/users/log-in")
    end
  end

  # email + password login. Counted per address and per IP before the
  # password is checked (RateLimit, :password_login), so guessing is
  # slow; a refusal says nothing about whether the account exists.
  defp create(conn, %{"user" => %{"email" => email, "password" => password} = user_params}, info)
       when is_binary(email) and is_binary(password) do
    ids = [address: email, ip: conn.assigns.client_ip]

    case RateLimit.check(:password_login, ids) do
      :ok ->
        log_in_with_password(conn, user_params, info)

      {:error, {:rate_limited, ms_left}} ->
        message =
          "You've tried to log in many times in a short while. " <>
            "Please try again #{RateLimit.try_again_text(ms_left)}."

        conn
        |> put_flash(:error, message)
        |> put_flash(:email, String.slice(email, 0, 160))
        |> redirect(to: ~p"/users/log-in")
    end
  end

  # Anything else: a field missing, or not text (only a hand-made
  # request can be like that). Back to the log-in page, as for a wrong
  # password, instead of an error page.
  defp create(conn, _params, _info) do
    conn
    |> put_flash(:error, "Invalid email or password")
    |> redirect(to: ~p"/users/log-in")
  end

  # Checks the password and logs in. Also used right after a password
  # change (update_password/2), which isn't counted: the user has just
  # typed their current password in a logged-in session.
  defp log_in_with_password(conn, user_params, info) do
    %{"email" => email, "password" => password} = user_params

    case Accounts.check_password_login(email, password) do
      {:ok, user} ->
        conn
        |> put_flash(:info, info)
        |> UserAuth.log_in_user(user, user_params)

      # A suspended or removed account, with the right password: only
      # someone who knows the password learns this.
      {:error, :suspended} ->
        conn
        |> put_flash(:error, suspended_message())
        |> redirect(to: ~p"/users/log-in")

      {:error, :removed} ->
        conn
        |> put_flash(:error, removed_message())
        |> redirect(to: ~p"/users/log-in")

      {:error, :invalid_credentials} ->
        # In order to prevent user enumeration attacks, don't disclose whether the email is registered.
        conn
        |> put_flash(:error, "Invalid email or password")
        |> put_flash(:email, String.slice(email, 0, 160))
        |> redirect(to: ~p"/users/log-in")
    end
  end

  @doc "What a suspended user is told when they log in."
  def suspended_message do
    "Your account has been suspended. Please contact us if you think this is a mistake."
  end

  @doc "What a user whose account was removed is told when they log in."
  def removed_message do
    "Your account has been removed. Please contact us if you think this is a mistake."
  end

  def update_password(conn, %{"user" => user_params}) do
    user = conn.assigns.current_scope.user
    true = Accounts.sudo_mode?(user)
    {:ok, {_user, expired_tokens}} = Accounts.update_user_password(user, user_params)

    # disconnect all existing LiveViews with old sessions
    UserAuth.disconnect_sessions(expired_tokens)

    conn
    |> put_session(:user_return_to, ~p"/users/settings")
    |> log_in_with_password(user_params, "Password updated successfully!")
  end

  def delete(conn, _params) do
    conn
    |> put_flash(:info, "Logged out successfully.")
    |> UserAuth.log_out_user()
  end
end
