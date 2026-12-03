defmodule ArtsyNeighbor.RateLimit do
  @moduledoc """
  How often people may do the things that cost the site something or
  could bother others: trying passwords, asking for emails, signing
  up, sending messages, starting conversations, reporting, adding
  photos.

  **All the limits are in `@limits` below.** To change one, change its
  number there; nothing else needs to change. Each line is one counter:

      {action, counted per, how many, in how long}

  An action can have more than one line (say one per email address and
  one per IP). It is refused as soon as any of its counters is full.
  A refused attempt counts nowhere: someone who keeps trying while
  refused doesn't use up their other counters, and doesn't add to the
  memory these counts take.

  Counted per:

  - `:address` — the email address typed, ignoring capitals and spaces
    around it (so `Ann@x.ca ` and `ann@x.ca` count together). It is
    counted before anyone looks the address up, so being refused
    doesn't tell whether an account with that address exists.
  - `:ip` — the visitor's internet address, as worked out by
    `ArtsyNeighborWeb.Plugs.ClientIp`. An IPv6 address counts by its
    first half (its "/64"): one home or phone usually gets a whole /64,
    so counting single IPv6 addresses would let one person use millions.
  - `:address_and_ip` — one address from one IP. For a tight limit on
    one address that a stranger elsewhere can't use up: their tries
    fill their own counter, not the owner's.
  - `:user` — the logged-in user's id.

  An address is kept only as a fingerprint (its SHA-256 hash): never
  as typed, so a very long one takes no more memory than a short one,
  and the counts hold no email addresses.

  Each counter's time window starts at its first attempt: "3 per 15
  minutes" allows 3 in the 15 minutes from someone's first try; the
  next try after that starts a new 15 minutes. (So someone can get up
  to twice the number just around the end of a window; that is fine
  for what these limits are for.)

  The counts are kept in memory (`ArtsyNeighbor.RateLimit.Counter`),
  not in the database: a restart or a deploy starts them from zero,
  and with more than one server each would count on its own.

  When a counter fills up, one warning goes to the log (which limit,
  and for a limit per user which user; never the address or the IP).
  The refusals after that, until its window ends, aren't logged, so
  someone hammering away can't flood the log.

  How pages use it:

      case RateLimit.check(:login_link, address: email, ip: client_ip) do
        :ok -> ...send the email...
        {:error, {:rate_limited, ms_left}} -> ...tell them to wait...
      end

  `refusal_message/2` gives the sentence the person sees ("... Please
  try again in 12 minutes.", or for a photo a clock time); the
  sentences are here too, below the limits, so all of it is in one
  place.
  """

  require Logger

  alias ArtsyNeighbor.RateLimit.Counter

  @minute 60 * 1000
  @hour 60 * @minute
  @day 24 * @hour

  # {action, counted per, how many, in how long}
  @limits [
    # Logging in with a password (UserSessionController).
    # Per address and IP: someone guessing one account's password.
    # Per address from anywhere: the same from many IPs; set high, so a
    # stranger has to keep at it to lock the owner out.
    # Per IP: one computer trying many accounts; generous, since a
    # library or a seniors' centre puts many people on one IP.
    {:password_login, :address_and_ip, 10, 15 * @minute},
    {:password_login, :address, 50, @hour},
    {:password_login, :ip, 50, 15 * @minute},

    # "Email me a log-in link" (UserLive.Login).
    # Per address and IP: one person asking for their own links.
    # Per address from anywhere: someone filling another's inbox. (The
    # owner can still log in meanwhile with a link from those emails.)
    # Per IP: one computer going through many addresses.
    {:login_link, :address_and_ip, 3, 15 * @minute},
    {:login_link, :address, 10, @hour},
    {:login_link, :ip, 20, @hour},

    # The email that confirms a new address (UserLive.Settings).
    # Counts emails actually sent (see check_without_counting/2).
    {:email_change, :user, 3, 15 * @minute},

    # New accounts (UserLive.Registration). Counts accounts actually
    # made, not tries with a mistake in the form.
    {:registration, :ip, 5, @hour},

    # Messages in a conversation (ConversationLive.Show), buyers and
    # vendors alike; counted once the message passes the form's checks
    # (an empty one doesn't count). Per minute: someone
    # pasting the same text again and again. Per day: a steady stream.
    {:message, :user, 20, @minute},
    {:message, :user, 300, @day},

    # Starting a conversation with an artist (artist page, work page:
    # "Send message", "Request to buy"; through
    # Conversations.open_conversation_with_artist/2). Opening one that
    # already exists doesn't count.
    {:new_conversation, :user, 20, @hour},

    # Order changes that post to the conversation and can be repeated
    # (ConversationLive.Show: a pick-up scheduled or cancelled, works
    # added, removed or their number changed), so nobody can flood the
    # other's conversation with them. Not "Request to buy" on a work's
    # page adding to an open order (decided: only the buyer's own order).
    {:order_change, :user, 60, @hour},

    # Reports of a person, work or review (FlagLive.New); counted once
    # the report passes the form's checks.
    {:report, :user, 10, @hour},

    # Photos checked when they're picked (PhotoUploads), per account.
    # Checking is what costs (time, memory, one of two slots), and it
    # happens whether or not the photo is saved, so each check counts.
    # An artist setting up a store adds maybe 20-50 in an evening.
    {:photo, :user, 100, @hour}
  ]

  @doc """
  The limits, as `{action, counted per, how many, in how long (ms)}`.
  For tests and for looking at them in the console.
  """
  def limits, do: @limits

  @doc """
  Says whether `action` may go ahead and, if so, counts it.

  `ids` gives a value for each "counted per" the action has, e.g.
  `[address: email, ip: client_ip]` or `[user: user_id]`. A missing one
  is a mistake in the code and raises.

  Returns `:ok`, or `{:error, {:rate_limited, ms_left}}` with how long
  until the last of the full counters starts again from zero. A refused
  attempt isn't counted.
  """
  def check(action, ids) do
    lines = limits_for(action)

    case full_counters(lines, ids) do
      [] -> count_all(lines, ids)
      full -> refusal(full)
    end
  end

  @doc """
  Says whether `action` may go ahead, without counting it. For actions
  where only a success counts (registration, a sent email): call this
  first, and `record/2` once it has worked. Two tries at the very same
  moment could both get through; that is fine here.

  Returns `:ok` or `{:error, {:rate_limited, ms_left}}`, like `check/2`.
  """
  def check_without_counting(action, ids) do
    case full_counters(limits_for(action), ids) do
      [] -> :ok
      full -> refusal(full)
    end
  end

  @doc "Counts one `action` that worked (see `check_without_counting/2`)."
  def record(action, ids) do
    action
    |> limits_for()
    |> Enum.each(fn {_action, _per, how_many, window_ms} = line ->
      count = Counter.inc(counter_key(line, ids), window_ms)
      if count == how_many, do: log_full(line, ids)
    end)

    :ok
  end

  @doc """
  Empties `action`'s counters for these ids, as if their time windows
  had ended: lets that person (or address, or IP) in again at once.
  For the console (e.g. someone locked out by mistake) and for tests.
  """
  def reset(action, ids) do
    action
    |> limits_for()
    |> Enum.each(fn {_action, _per, _how_many, window_ms} = line ->
      Counter.set(counter_key(line, ids), window_ms, 0)
    end)

    :ok
  end

  @doc """
  What the person is told when `action` is refused, with how long to
  wait (`ms_left` from `check/2`).
  """
  def refusal_message(action, ms_left) do
    wait = try_again_text(ms_left)

    case action do
      :password_login ->
        "You've tried to log in many times in a short while. Please try again #{wait}."

      :login_link ->
        "You've asked for several log-in emails in a short while. " <>
          "Please look for the ones already sent (also in your spam folder), " <>
          "or try again #{wait}."

      :email_change ->
        "You've asked for several confirmation emails in a short while. " <>
          "Please try again #{wait}."

      :registration ->
        "Several accounts have been made from this internet connection in a short while. " <>
          "Please try again #{wait}."

      :message ->
        "You've sent a lot of messages in a short while. Your message is still in the box: " <>
          "please try sending it again #{wait}."

      :new_conversation ->
        "You've started a lot of new conversations in a short while. " <>
          "Please try again #{wait}."

      :order_change ->
        "You've changed orders many times in a short while. Please try again #{wait}."

      :report ->
        "You've sent several reports in a short while. Please try again #{wait}. " <>
          "If something is urgent, please contact us."

      # The photo keeps this message on screen, so it gives a clock
      # time rather than "in 12 minutes", which would go stale.
      :photo ->
        "You've added a lot of photos in a short time, so this one wasn't checked. " <>
          "You can add more from #{clock_time_after(ms_left)}: please press Try again then."
    end
  end

  @doc """
  The local time (the site's time zone) `ms_left` from now, rounded up
  to the minute, e.g. "3:45 PM".
  """
  def clock_time_after(ms_left) do
    timezone = Application.fetch_env!(:artsy_neighbor, :timezone)
    then_ms = System.system_time(:millisecond) + ms_left
    # Rounded up, so it's never a minute too early.
    whole_minute_ms = div(then_ms + @minute - 1, @minute) * @minute

    whole_minute_ms
    |> DateTime.from_unix!(:millisecond)
    |> DateTime.shift_zone!(timezone)
    |> Calendar.strftime("%-I:%M %p")
  end

  @doc """
  How long until someone may try again, in words for the message they
  see: "in 1 minute", "in 12 minutes", "in about 3 hours".
  """
  def try_again_text(ms_left) do
    minutes = max(div(ms_left + @minute - 1, @minute), 1)

    cond do
      minutes == 1 -> "in 1 minute"
      minutes <= 90 -> "in #{minutes} minutes"
      true -> "in about #{round(minutes / 60)} hours"
    end
  end

  # The lines of @limits for one action. An action with no line is a
  # mistake in the code (a typo would otherwise mean "no limit").
  defp limits_for(action) do
    case Enum.filter(@limits, fn {name, _per, _how_many, _window} -> name == action end) do
      [] -> raise ArgumentError, "no rate limit is defined for #{inspect(action)}"
      lines -> lines
    end
  end

  # The counters of these lines that are already full, each with how
  # long until its window ends. Only looks; counts nothing.
  defp full_counters(lines, ids) do
    Enum.flat_map(lines, fn {_action, _per, how_many, window_ms} = line ->
      key = counter_key(line, ids)

      if Counter.get(key, window_ms) >= how_many do
        [ms_left(key, window_ms)]
      else
        []
      end
    end)
  end

  # Counts the attempt on every line. Two attempts at the same moment
  # can both pass full_counters/2; then Hammer refuses the one that
  # goes over, and so do we.
  defp count_all(lines, ids) do
    over =
      Enum.flat_map(lines, fn {_action, _per, how_many, window_ms} = line ->
        case Counter.hit(counter_key(line, ids), window_ms, how_many) do
          {:allow, ^how_many} ->
            log_full(line, ids)
            []

          {:allow, _count} ->
            []

          {:deny, ms_left} ->
            [ms_left]
        end
      end)

    case over do
      [] -> :ok
      _some -> refusal(over)
    end
  end

  defp refusal(waits), do: {:error, {:rate_limited, Enum.max(waits)}}

  # expires_at is when this counter's window ends, in ms since 1970
  # (the clock Hammer uses).
  defp ms_left(key, window_ms) do
    ms_left = Counter.expires_at(key, window_ms) - System.system_time(:millisecond)
    max(ms_left, 0)
  end

  # Once per window, when a counter fills up. Says which limit, and for
  # a limit per user which user. Never the email address or the IP:
  # logs must not hold those.
  defp log_full({action, per, how_many, window_ms}, ids) do
    who =
      case per do
        :user -> ", user #{Keyword.fetch!(ids, :user)}"
        _address_or_ip -> ""
      end

    Logger.warning(
      "Rate limit reached: #{action} (#{how_many} per #{window_text(window_ms)}, " <>
        "counted per #{per}#{who}); more tries are refused until the window ends"
    )
  end

  # "15 min", "1 h", "24 h": for the log only.
  defp window_text(window_ms) when window_ms < @hour, do: "#{div(window_ms, @minute)} min"
  defp window_text(window_ms), do: "#{div(window_ms, @hour)} h"

  # One counter per line of @limits and per person/address/IP. The
  # window's length is part of the key, so two lines of one action
  # (say per minute and per day) never share a counter.
  defp counter_key({action, per, _how_many, window_ms}, ids) do
    {action, per, window_ms, counted_value(per, ids)}
  end

  defp counted_value(:address, ids), do: address_fingerprint(Keyword.fetch!(ids, :address))
  defp counted_value(:ip, ids), do: ip_group(Keyword.fetch!(ids, :ip))
  defp counted_value(:user, ids), do: user_id(Keyword.fetch!(ids, :user))

  defp counted_value(:address_and_ip, ids) do
    {counted_value(:address, ids), counted_value(:ip, ids)}
  end

  # The address's SHA-256 hash (32 bytes whatever its length), after
  # removing spaces around it and capitals.
  defp address_fingerprint(email) when is_binary(email) do
    normalized = email |> String.trim() |> String.downcase()
    :crypto.hash(:sha256, normalized)
  end

  defp user_id(user_id) when is_integer(user_id), do: user_id

  # An IPv4 address counts as itself; an IPv6 one by its first four
  # groups (the /64 a home or phone usually gets); an IPv4 address
  # written the IPv6 way (::ffff:1.2.3.4) counts as the IPv4 one.
  # ClientIp only ever gives an address; anything else would share one
  # counter.
  defp ip_group(ip) when is_binary(ip) do
    case :inet.parse_strict_address(String.to_charlist(ip)) do
      {:ok, {_a, _b, _c, _d} = ipv4} ->
        :inet.ntoa(ipv4) |> to_string()

      {:ok, {0, 0, 0, 0, 0, 0xFFFF, _g, _h} = mapped} ->
        :inet.ipv4_mapped_ipv6_address(mapped) |> :inet.ntoa() |> to_string()

      {:ok, {a, b, c, d, _e, _f, _g, _h}} ->
        prefix = :inet.ntoa({a, b, c, d, 0, 0, 0, 0}) |> to_string()
        prefix <> "/64"

      {:error, _reason} ->
        "not an address"
    end
  end
end
