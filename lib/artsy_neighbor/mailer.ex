defmodule ArtsyNeighbor.Mailer do
  use Swoosh.Mailer, otp_app: :artsy_neighbor

  require Logger

  @doc """
  Sends `email` and never crashes the caller.

  `kind` is a fixed name for this sort of email (e.g. `:login_link`)
  and `ids` say whom it was for (e.g. `[user_id: 5]` or
  `[order_id: 12]`). Both are only for the log, so that a failed email
  can be traced to the account or order it belonged to.

  Returns `{:ok, email}` when the mailer took it, or `{:error, reason}`
  when it didn't: the mailer returned an error, raised, threw or exited
  (on the deployed site, until real mail is set up, the dev "local
  mailbox" isn't running, so every send exits). A failure is logged as
  an error: someone didn't get their link. Callers decide what to tell
  the person; none of them should assume the mail went out.

  Every email in the app goes through here (the notifier modules call
  it), not through `deliver/1` directly.
  """
  def send_email(%Swoosh.Email{} = email, kind, ids \\ []) when is_atom(kind) do
    result =
      try do
        deliver(email)
      rescue
        exception -> {:error, {:raised, exception}}
      catch
        :exit, reason -> {:error, {:exited, reason}}
        :throw, value -> {:error, {:thrown, value}}
      end

    case result do
      {:ok, _metadata} ->
        {:ok, email}

      {:error, reason} ->
        # The ids go into the message, to be readable in `fly logs`, and
        # into the log metadata, for a log service to search by later.
        Logger.error(
          "[Mailer] Email #{kind}#{describe_ids(ids)} was not sent: #{describe_failure(reason)}",
          ids
        )

        {:error, reason}
    end
  end

  # " (user_id=5)" for [user_id: 5]; nothing when there are no ids.
  defp describe_ids([]), do: ""

  defp describe_ids(ids) do
    parts =
      Enum.map(ids, fn {name, value} -> "#{name}=#{value}" end)

    " (" <> Enum.join(parts, ", ") <> ")"
  end

  # A short description of why sending failed, for the log.
  #
  # It must never contain the email itself or anything personal: an
  # email's text holds log-in and confirmation links (anyone with such a
  # link can log in), and an exit reason often contains the whole email
  # (a failed `GenServer.call` carries the message it tried to send).
  # An exception's message or a mail service's reply may also repeat the
  # recipient's address. So only the kind of failure is logged.
  defp describe_failure({:exited, reason}), do: "the mailer exited (#{failure_kind(reason)})"
  defp describe_failure({:thrown, value}), do: "the mailer threw (#{failure_kind(value)})"

  defp describe_failure({:raised, exception}),
    do: "the mailer raised #{inspect(exception.__struct__)}"

  defp describe_failure(reason), do: "the mailer returned an error (#{failure_kind(reason)})"

  # The outer shape of a failure reason, with no strings from inside it:
  # `:noproc` from `{:noproc, details}`, `550` from `{550, "<a@b.c> ..."}`.
  defp failure_kind(reason) when is_atom(reason) or is_integer(reason), do: inspect(reason)

  defp failure_kind(reason) when is_tuple(reason) and tuple_size(reason) > 0 do
    first = elem(reason, 0)

    if is_atom(first) or is_integer(first) do
      inspect(first)
    else
      "unknown"
    end
  end

  defp failure_kind(_reason), do: "unknown"
end
