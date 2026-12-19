defmodule ArtsyNeighbor.Accounts.UserNotifier do
  import Swoosh.Email

  alias ArtsyNeighbor.Mailer
  alias ArtsyNeighbor.Accounts.User
  alias ArtsyNeighbor.Accounts.UserToken

  # Delivers the email to `user` using the application mailer. `kind`
  # and the user's id are only for the log if sending fails.
  defp deliver(user, kind, subject, body) do
    email =
      new()
      |> to(user.email)
      |> from(Mailer.sender())
      |> subject(subject)
      |> text_body(body)

    # Never crashes; {:error, reason} when the mail wasn't sent.
    Mailer.send_email(email, kind, user_id: user.id)
  end

  @doc """
  Deliver instructions to update a user email.
  """
  def deliver_update_email_instructions(user, url) do
    days = UserToken.change_email_validity_in_days()
    name = ArtsyNeighbor.platform_name()

    deliver(user, :change_email_link, "Confirm your new email address for #{name}", """
    #{greeting(user)}

    You asked to change the email address of your #{name} account
    to this one. To confirm, open this link:

    #{url}

    The link works for #{days} days. If the site asks you to log in
    first, use your current address (the one you are changing from);
    the change then goes through.

    If you didn't ask for this, you can ignore this email: your account
    keeps its current address.

    #{Mailer.signature()}
    """)
  end

  @doc """
  Deliver instructions to log in with a magic link.
  """
  def deliver_login_instructions(user, url) do
    case user do
      %User{confirmed_at: nil} -> deliver_confirmation_instructions(user, url)
      _ -> deliver_magic_link_instructions(user, url)
    end
  end

  defp deliver_magic_link_instructions(user, url) do
    minutes = UserToken.magic_link_validity_in_minutes()
    name = ArtsyNeighbor.platform_name()

    deliver(user, :login_link, "Your link to log in to #{name}", """
    #{greeting(user)}

    To log in to #{name}, open this link:

    #{url}

    The link works once, for #{minutes} minutes. If it has expired, you
    can ask for a new one on the log-in page.

    If you didn't ask for this, you can ignore this email.

    #{Mailer.signature()}
    """)
  end

  # Sent when someone registers, and again if they ask for a log-in
  # link before they have used the first one.
  defp deliver_confirmation_instructions(user, url) do
    minutes = UserToken.magic_link_validity_in_minutes()
    name = ArtsyNeighbor.platform_name()

    deliver(user, :confirmation_link, "Welcome to #{name}: please confirm your email", """
    #{greeting(user)}

    Thank you for joining #{name}! To confirm your email address
    and log in, open this link:

    #{url}

    The link works once, for #{minutes} minutes. If it has expired, you
    can ask for a new one on the log-in page.

    If you didn't sign up for #{name}, you can ignore this email.

    #{Mailer.signature()}
    """)
  end

  # "Hi anna_k," with the username people chose, never their email
  # address. Older accounts may have no username.
  defp greeting(%User{username: username}) when is_binary(username) and username != "" do
    "Hi #{username},"
  end

  defp greeting(_user), do: "Hello,"
end
