defmodule ArtsyNeighbor.RateLimitTest do
  # The counts are shared by all tests running at once, so every test
  # here uses addresses, IPs and user ids no other test uses.
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias ArtsyNeighbor.RateLimit

  defp unique_email, do: "limit#{System.unique_integer([:positive])}@example.com"

  defp unique_ip do
    {a, b, c, d} = ArtsyNeighborWeb.ConnCase.unique_ip()
    "#{a}.#{b}.#{c}.#{d}"
  end

  defp unique_user_id, do: System.unique_integer([:positive])

  # How many `action` allows per `per`, from the table in RateLimit, so
  # the tests follow when a number there changes.
  defp how_many(action, per) do
    {^action, ^per, how_many, _window} =
      Enum.find(RateLimit.limits(), fn {name, counted_per, _how_many, _window} ->
        name == action and counted_per == per
      end)

    how_many
  end

  # Makes `times` attempts, each with the ids `ids_fun` gives, and
  # returns what was logged meanwhile.
  defp attempts(action, times, ids_fun) do
    capture_log(fn ->
      for _attempt <- 1..times do
        RateLimit.check(action, ids_fun.())
      end
    end)
  end

  describe "the table of limits" do
    test "every line has a known 'counted per' and positive numbers" do
      for {action, per, how_many, window_ms} <- RateLimit.limits() do
        assert is_atom(action)
        assert per in [:address, :ip, :address_and_ip, :user]
        assert is_integer(how_many) and how_many > 0
        assert is_integer(window_ms) and window_ms > 0
      end
    end

    test "every action has a message for when it's refused, saying how long" do
      for {action, _per, _how_many, _window_ms} <- RateLimit.limits() do
        message = RateLimit.refusal_message(action, :timer.minutes(12))

        # A photo's message stays on screen, so it gives a clock time.
        how_long = if action == :photo, do: ~r/from \d{1,2}:\d{2} [AP]M/, else: ~r/in 12 minutes/
        assert message =~ how_long, "#{action} doesn't say how long to wait"
      end
    end

    test "clock_time_after/1 gives the local time, rounded up to the minute" do
      text = RateLimit.clock_time_after(:timer.minutes(12))
      assert text =~ ~r/^\d{1,2}:\d{2} [AP]M$/

      timezone = Application.fetch_env!(:artsy_neighbor, :timezone)

      expected_earliest =
        DateTime.utc_now()
        |> DateTime.add(12, :minute)
        |> DateTime.shift_zone!(timezone)
        |> Calendar.strftime("%-I:%M %p")

      expected_latest =
        DateTime.utc_now()
        |> DateTime.add(13, :minute)
        |> DateTime.shift_zone!(timezone)
        |> Calendar.strftime("%-I:%M %p")

      assert text in [expected_earliest, expected_latest]
    end

    test "two lines of one action (per minute, per day) are separate counters" do
      user_id = unique_user_id()

      per_minute =
        Enum.find_value(RateLimit.limits(), fn {action, _per, how_many, window_ms} ->
          if action == :message and window_ms == :timer.minutes(1), do: how_many
        end)

      attempts(:message, per_minute, fn -> [user: user_id] end)

      # Refused by the per-minute counter (so less than a minute to
      # wait), not by the per-day one, which is far from full.
      assert {:error, {:rate_limited, ms_left}} = RateLimit.check(:message, user: user_id)
      assert ms_left <= :timer.minutes(1)
    end
  end

  describe "check/2" do
    test "allows up to the limit, then refuses with how long to wait" do
      user_id = unique_user_id()

      capture_log(fn ->
        for _attempt <- 1..how_many(:email_change, :user) do
          assert RateLimit.check(:email_change, user: user_id) == :ok
        end
      end)

      assert {:error, {:rate_limited, ms_left}} = RateLimit.check(:email_change, user: user_id)
      assert ms_left > 0
      assert ms_left <= :timer.minutes(15)
    end

    test "each user, address and IP has its own count" do
      user_id = unique_user_id()
      attempts(:email_change, how_many(:email_change, :user), fn -> [user: user_id] end)

      assert RateLimit.check(:email_change, user: unique_user_id()) == :ok
    end

    test "refuses when any one of an action's counters is full" do
      ip = unique_ip()

      # Many addresses from one IP: each address is far from its limit,
      # but the IP's counter fills up.
      attempts(:login_link, how_many(:login_link, :ip), fn ->
        [address: unique_email(), ip: ip]
      end)

      assert {:error, {:rate_limited, _ms}} =
               RateLimit.check(:login_link, address: unique_email(), ip: ip)

      # Another IP is fine.
      assert RateLimit.check(:login_link, address: unique_email(), ip: unique_ip()) == :ok
    end

    test "a refused attempt counts nowhere" do
      ip = unique_ip()
      email = unique_email()

      attempts(:login_link, how_many(:login_link, :ip), fn ->
        [address: unique_email(), ip: ip]
      end)

      # Refused again and again because the IP is full: had these been
      # counted, the address's own counter would now be full too.
      for _refused <- 1..(how_many(:login_link, :address) + 1) do
        assert {:error, _} = RateLimit.check(:login_link, address: email, ip: ip)
      end

      assert RateLimit.check(:login_link, address: email, ip: unique_ip()) == :ok
    end

    test "per address and IP: tries from elsewhere don't fill the owner's counter" do
      email = unique_email()
      stranger_ip = unique_ip()

      attempts(:password_login, how_many(:password_login, :address_and_ip), fn ->
        [address: email, ip: stranger_ip]
      end)

      assert {:error, _} = RateLimit.check(:password_login, address: email, ip: stranger_ip)
      assert RateLimit.check(:password_login, address: email, ip: unique_ip()) == :ok
    end

    test "per address from anywhere: many IPs together are refused at the ceiling" do
      email = unique_email()

      attempts(:password_login, how_many(:password_login, :address), fn ->
        [address: email, ip: unique_ip()]
      end)

      assert {:error, _} = RateLimit.check(:password_login, address: email, ip: unique_ip())
    end

    test "an address counts the same whatever its capitals and spaces" do
      email = unique_email()

      attempts(:login_link, how_many(:login_link, :address), fn ->
        [address: email, ip: unique_ip()]
      end)

      assert {:error, _} =
               RateLimit.check(:login_link,
                 address: "  " <> String.upcase(email),
                 ip: unique_ip()
               )
    end

    test "an address is kept only as a fingerprint, however long" do
      long_email = String.duplicate("x", 100_000) <> unique_email()

      assert RateLimit.check(:login_link, address: long_email, ip: unique_ip()) == :ok

      holds_address? = fn entry ->
        entry |> :erlang.term_to_binary() |> :binary.match(unique_part(long_email)) != :nomatch
      end

      refute Enum.any?(:ets.tab2list(ArtsyNeighbor.RateLimit.Counter), holds_address?)
    end

    test "IPv6 addresses count by their first half (/64)" do
      n = System.unique_integer([:positive])
      group_3 = Integer.to_string(rem(n, 65_536), 16)
      group_4 = Integer.to_string(rem(div(n, 65_536), 65_536), 16)
      prefix = "2001:db8:#{group_3}:#{group_4}"

      capture_log(fn ->
        for i <- 1..how_many(:registration, :ip) do
          RateLimit.record(:registration, ip: "#{prefix}::#{i}")
        end
      end)

      assert {:error, _} = RateLimit.check_without_counting(:registration, ip: "#{prefix}::ffff")

      # The next /64 along (the 2nd group differs) is a separate counter.
      other_prefix = "2001:db9:#{group_3}:#{group_4}"
      assert RateLimit.check_without_counting(:registration, ip: "#{other_prefix}::1") == :ok
    end

    test "an IPv4 address written the IPv6 way counts as the IPv4 address" do
      ip = unique_ip()

      capture_log(fn ->
        for _i <- 1..how_many(:registration, :ip) do
          RateLimit.record(:registration, ip: "::ffff:" <> ip)
        end
      end)

      assert {:error, _} = RateLimit.check_without_counting(:registration, ip: ip)
    end

    test "an action with no limit, or a missing id, is a mistake that raises" do
      assert_raise ArgumentError, fn -> RateLimit.check(:no_such_action, user: 1) end
      assert_raise KeyError, fn -> RateLimit.check(:login_link, address: unique_email()) end
    end
  end

  describe "the log" do
    test "one warning when a counter fills up, none for the refusals after it" do
      email = unique_email()
      ip = unique_ip()
      limit = how_many(:login_link, :address_and_ip)

      before_full = attempts(:login_link, limit - 1, fn -> [address: email, ip: ip] end)
      refute before_full =~ "Rate limit reached"

      filling = attempts(:login_link, 1, fn -> [address: email, ip: ip] end)
      assert filling =~ "Rate limit reached: login_link"
      assert filling =~ "counted per address_and_ip"

      refusals = attempts(:login_link, 20, fn -> [address: email, ip: ip] end)
      refute refusals =~ "Rate limit reached"
    end

    test "never holds the address or the IP" do
      email = unique_email()
      ip = unique_ip()

      log =
        attempts(:login_link, how_many(:login_link, :address_and_ip) + 1, fn ->
          [address: email, ip: ip]
        end)

      assert log =~ "Rate limit reached"
      refute log =~ email
      refute log =~ ip
    end

    test "names the user for a limit per user" do
      user_id = unique_user_id()
      log = attempts(:email_change, how_many(:email_change, :user), fn -> [user: user_id] end)
      assert log =~ "user #{user_id}"
    end

    test "record/2 also warns when it fills a counter" do
      ip = unique_ip()

      log =
        capture_log(fn ->
          for _i <- 1..how_many(:registration, :ip) do
            RateLimit.record(:registration, ip: ip)
          end
        end)

      assert log =~ "Rate limit reached: registration"
    end
  end

  describe "check_without_counting/2 and record/2" do
    test "checking doesn't count; recording does" do
      ip = unique_ip()
      limit = how_many(:registration, :ip)

      for _check <- 1..(limit + 3) do
        assert RateLimit.check_without_counting(:registration, ip: ip) == :ok
      end

      capture_log(fn ->
        for _success <- 1..limit do
          assert RateLimit.record(:registration, ip: ip) == :ok
        end
      end)

      assert {:error, {:rate_limited, ms_left}} =
               RateLimit.check_without_counting(:registration, ip: ip)

      assert ms_left > 0
      assert ms_left <= :timer.hours(1)
    end
  end

  describe "try_again_text/1" do
    test "says how long in words" do
      assert RateLimit.try_again_text(0) == "in 1 minute"
      assert RateLimit.try_again_text(30_000) == "in 1 minute"
      assert RateLimit.try_again_text(60_000) == "in 1 minute"
      assert RateLimit.try_again_text(61_000) == "in 2 minutes"
      assert RateLimit.try_again_text(:timer.minutes(15)) == "in 15 minutes"
      assert RateLimit.try_again_text(:timer.minutes(90)) == "in 90 minutes"
      assert RateLimit.try_again_text(:timer.hours(5)) == "in about 5 hours"
    end
  end

  # The part of a test address that no other test's entry can hold (the
  # unique "limit123@example.com" at its end).
  defp unique_part(email), do: String.slice(email, -40, 40)
end
