defmodule ArtsyNeighborWeb.RateLimitsTest do
  @moduledoc """
  The pages that check a rate limit (ArtsyNeighbor.RateLimit) refuse
  once it's reached, with a message saying when to try again.

  Each test has its own IP (ConnCase) and addresses. To reach a limit
  quickly, most tests fill the counter with RateLimit.check/2 first and
  then make the one request that should be refused; one test per page
  makes the requests through the page itself, to show the page counts.
  """
  use ArtsyNeighborWeb.ConnCase, async: true

  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest
  import ArtsyNeighbor.AccountsFixtures
  import Ecto.Query

  alias ArtsyNeighbor.Accounts
  alias ArtsyNeighbor.Accounts.UserToken
  alias ArtsyNeighbor.RateLimit
  alias ArtsyNeighbor.Repo

  # How many `action` allows per `per`, from the table in RateLimit.
  defp how_many(action, per) do
    {^action, ^per, how_many, _window} =
      Enum.find(RateLimit.limits(), fn {name, counted_per, _how_many, _window} ->
        name == action and counted_per == per
      end)

    how_many
  end

  defp ip_text(conn), do: conn.remote_ip |> :inet.ntoa() |> to_string()

  defp other_ip do
    {a, b, c, d} = unique_ip()
    "#{a}.#{b}.#{c}.#{d}"
  end

  # Counts `times` attempts, ignoring whether they were allowed.
  defp fill(action, times, ids_fun) do
    capture_log(fn ->
      for _attempt <- 1..times do
        RateLimit.check(action, ids_fun.())
      end
    end)
  end

  defp login_tokens(user) do
    Repo.aggregate(
      from(t in UserToken, where: t.user_id == ^user.id and t.context == "login"),
      :count
    )
  end

  describe "logging in with a password" do
    setup do
      %{user: user_fixture() |> set_password()}
    end

    test "the page counts each try; once full, even the right password is refused",
         %{conn: conn, user: user} do
      # All but one of the tries allowed for this address from this IP.
      fill(:password_login, how_many(:password_login, :address_and_ip) - 1, fn ->
        [address: user.email, ip: ip_text(conn)]
      end)

      # The last allowed try, through the page, with a wrong password.
      log =
        capture_log(fn ->
          wrong =
            post(conn, ~p"/users/log-in", %{
              "user" => %{"email" => user.email, "password" => "not the password"}
            })

          assert Phoenix.Flash.get(wrong.assigns.flash, :error) == "Invalid email or password"
        end)

      assert log =~ "Rate limit reached: password_login"

      refused =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      refute get_session(refused, :user_token)
      assert redirected_to(refused) == ~p"/users/log-in"

      assert Phoenix.Flash.get(refused.assigns.flash, :error) =~
               "You've tried to log in many times in a short while. Please try again in "

      # The address stays in the form.
      assert Phoenix.Flash.get(refused.assigns.flash, :email) == user.email
    end

    test "too many tries from one IP are refused, whatever the address",
         %{conn: conn, user: user} do
      ip = ip_text(conn)

      fill(:password_login, how_many(:password_login, :ip), fn ->
        [address: unique_user_email(), ip: ip]
      end)

      refused =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      refute get_session(refused, :user_token)
      assert Phoenix.Flash.get(refused.assigns.flash, :error) =~ "many times"
    end

    test "a stranger's tries from elsewhere don't lock the owner out",
         %{conn: conn, user: user} do
      stranger_ip = other_ip()

      fill(:password_login, how_many(:password_login, :address_and_ip) + 5, fn ->
        [address: user.email, ip: stranger_ip]
      end)

      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      assert get_session(conn, :user_token)
    end

    test "many tries for one address from many IPs are refused at the ceiling",
         %{conn: conn, user: user} do
      fill(:password_login, how_many(:password_login, :address), fn ->
        [address: user.email, ip: other_ip()]
      end)

      refused =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => user.email, "password" => valid_user_password()}
        })

      refute get_session(refused, :user_token)
      assert Phoenix.Flash.get(refused.assigns.flash, :error) =~ "many times"
    end

    test "changing the password logs in again even when the counter is full",
         %{conn: conn, user: user} do
      fill(:password_login, how_many(:password_login, :address_and_ip), fn ->
        [address: user.email, ip: ip_text(conn)]
      end)

      fill(:password_login, how_many(:password_login, :address), fn ->
        [address: user.email, ip: other_ip()]
      end)

      new_password = "a new password!"

      conn =
        conn
        |> log_in_user(user)
        |> post(~p"/users/update-password", %{
          "user" => %{
            "email" => user.email,
            "password" => new_password,
            "password_confirmation" => new_password
          }
        })

      assert get_session(conn, :user_token)
      assert redirected_to(conn) == ~p"/users/settings"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Password updated"
    end
  end

  describe "a log-in request with fields missing or not text" do
    # Only a hand-made request can look like these; they go back to the
    # log-in page instead of an error page.
    test "goes back to the log-in page", %{conn: conn} do
      for user_params <- [
            %{"email" => "someone@example.com"},
            %{"email" => ["someone@example.com"], "password" => "x"},
            %{"email" => "someone@example.com", "password" => %{"a" => "b"}},
            %{"token" => ["abc"]}
          ] do
        conn = post(conn, ~p"/users/log-in", %{"user" => user_params})

        assert redirected_to(conn) == ~p"/users/log-in"
        assert Phoenix.Flash.get(conn.assigns.flash, :error) == "Invalid email or password"
      end

      conn = post(conn, ~p"/users/log-in", %{"user" => "not a map"})
      assert redirected_to(conn) == ~p"/users/log-in"
    end
  end

  describe "\"Email me a log-in link\"" do
    test "the page counts each email; once full, nothing more is sent", %{conn: conn} do
      user = user_fixture()

      log =
        capture_log(fn ->
          for _email <- 1..how_many(:login_link, :address_and_ip) do
            {:ok, lv, _html} = live(conn, ~p"/users/log-in")

            {:ok, _lv, html} =
              form(lv, "#login_form_magic", user: %{email: user.email})
              |> render_submit()
              |> follow_redirect(conn, ~p"/users/log-in")

            assert html =~ "If your email is in our system"
          end
        end)

      assert log =~ "Rate limit reached: login_link"

      tokens_before = login_tokens(user)

      {:ok, lv, _html} = live(conn, ~p"/users/log-in")
      html = form(lv, "#login_form_magic", user: %{email: user.email}) |> render_submit()

      assert html =~ "You&#39;ve asked for several log-in emails in a short while."
      assert html =~ "try again in "
      assert login_tokens(user) == tokens_before
    end

    test "an address with no account gets the same refusal", %{conn: conn} do
      email = unique_user_email()

      fill(:login_link, how_many(:login_link, :address), fn ->
        [address: email, ip: other_ip()]
      end)

      {:ok, lv, _html} = live(conn, ~p"/users/log-in")
      html = form(lv, "#login_form_magic", user: %{email: email}) |> render_submit()
      assert html =~ "You&#39;ve asked for several log-in emails in a short while."
    end

    test "too many from one IP are refused, whatever the address", %{conn: conn} do
      user = user_fixture()
      ip = ip_text(conn)

      fill(:login_link, how_many(:login_link, :ip), fn ->
        [address: unique_user_email(), ip: ip]
      end)

      {:ok, lv, _html} = live(conn, ~p"/users/log-in")
      html = form(lv, "#login_form_magic", user: %{email: user.email}) |> render_submit()
      assert html =~ "You&#39;ve asked for several log-in emails in a short while."
      assert login_tokens(user) == 0
    end
  end

  describe "registering" do
    defp register(conn, email) do
      {:ok, lv, _html} = live(conn, ~p"/users/register")

      lv
      |> form("#registration_form", user: valid_user_attributes(email: email))
      |> render_submit()
    end

    test "counts only accounts made; once full, no account is made", %{conn: conn} do
      ip = ip_text(conn)
      limit = how_many(:registration, :ip)

      # All but one of the accounts allowed from this IP.
      for _account <- 1..(limit - 1) do
        RateLimit.record(:registration, ip: ip)
      end

      assert RateLimit.check_without_counting(:registration, ip: ip) == :ok

      # A try with a mistake (an address already taken) doesn't count.
      taken = user_fixture()
      {:ok, lv, _html} = live(conn, ~p"/users/register")

      html =
        lv
        |> form("#registration_form", user: valid_user_attributes(email: taken.email))
        |> render_submit()

      assert html =~ "has already been taken"

      # The last allowed account, through the page.
      email = unique_user_email()

      log =
        capture_log(fn ->
          assert {:error, {:live_redirect, %{to: "/users/log-in"}}} = register(conn, email)
        end)

      assert log =~ "Rate limit reached: registration"
      assert Accounts.get_user_by_email(email)

      # The next is refused, and the form keeps what was typed.
      refused_email = unique_user_email()
      html = register(conn, refused_email)

      assert html =~
               "Several accounts have been made from this internet connection in a short while."

      assert html =~ refused_email
      refute Accounts.get_user_by_email(refused_email)
    end
  end

  describe "changing the email address" do
    setup %{conn: conn} do
      user = user_fixture()
      %{conn: log_in_user(conn, user), user: user}
    end

    test "the page counts each email; once full, nothing more is sent",
         %{conn: conn, user: user} do
      {:ok, lv, _html} = live(conn, ~p"/users/settings")

      log =
        capture_log(fn ->
          for _email <- 1..how_many(:email_change, :user) do
            html =
              lv
              |> form("#email_form", %{"user" => %{"email" => unique_user_email()}})
              |> render_submit()

            assert html =~ "A link to confirm your email"
          end
        end)

      assert log =~ "Rate limit reached: email_change"
      assert log =~ "user #{user.id}"

      change_tokens = fn ->
        Repo.aggregate(
          from(t in UserToken, where: t.user_id == ^user.id and like(t.context, "change:%")),
          :count
        )
      end

      tokens_before = change_tokens.()

      html =
        lv
        |> form("#email_form", %{"user" => %{"email" => unique_user_email()}})
        |> render_submit()

      assert html =~ "You&#39;ve asked for several confirmation emails in a short while."
      assert change_tokens.() == tokens_before
    end
  end
end
