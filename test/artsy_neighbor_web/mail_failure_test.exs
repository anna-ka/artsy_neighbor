defmodule ArtsyNeighborWeb.MailFailureTest do
  @moduledoc """
  When an email can't be sent, nothing crashes (audit C-3, 2026-11-27).

  Before Postmark (2026-12-18) every send on the deployed site failed:
  the mailer was the dev "local mailbox", which doesn't run in a
  release, so each send exited. That crashed registration, "Log in with email" (only for addresses
  with an account, which also gave away who is registered), changing
  the email in settings, and the buyer's page on completing a pickup.
  Now every email goes through `Mailer.send_email/3`, which logs the
  failure and returns `{:error, reason}`, and each page says what
  happened instead of crashing.

  These tests swap the app's mailer for one that fails, so this module
  runs with `async: false`: no other test runs at the same time.
  """
  use ArtsyNeighborWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest
  import ArtsyNeighbor.AccountsFixtures
  import ArtsyNeighbor.ArtistsFixtures
  import ArtsyNeighbor.ProductsFixtures

  alias ArtsyNeighbor.{Accounts, Conversations, Mailer, Orders, Repo}
  alias ArtsyNeighbor.Accounts.{Scope, User, UserToken}

  # Stands in for the real mailer and fails the way the test asks for:
  # returns an error, raises, throws, or exits. `:exit` is what happened
  # on the deployed site before Postmark (a call to a process that isn't
  # running); its exit reason carries the whole email, log-in link
  # included. `:postmark` is Postmark refusing the email (here: the
  # account still pending approval), `:timeout` a network error, after
  # which the email may still have gone out. Each failure that can
  # carries the recipient's address, as a mail service's reply or an
  # exception's message might, to check it stays out of the log.
  defmodule FailingMailAdapter do
    use Swoosh.Adapter

    @impl true
    def deliver(email, _config) do
      [{_name, address}] = email.to

      case Application.fetch_env!(:artsy_neighbor, :failing_mail_mode) do
        :error -> {:error, {550, "<#{address}>: mailbox unavailable"}}
        :raise -> raise "mail service exploded on #{address}"
        :throw -> throw({:bounced, address})
        :exit -> GenServer.call(:mailbox_that_is_not_running, {:push, email})
        :postmark -> {:error, {422, postmark_refusal(address)}}
        :timeout -> {:error, %Req.TransportError{reason: :timeout}}
      end
    end

    # What Postmark answers while the account awaits approval (its
    # message names the recipient).
    defp postmark_refusal(address) do
      %{
        "ErrorCode" => 412,
        "Message" =>
          "While your account is pending approval, all recipients must " <>
            "share the same domain as the 'From' address. Not allowed: #{address}"
      }
    end
  end

  defp test_email do
    Swoosh.Email.new(
      to: "someone@example.com",
      from: {"Test", "contact@example.com"},
      subject: "Log in instructions",
      text_body: "Your secret link: http://localhost/users/log-in/SECRET-TOKEN"
    )
  end

  # True when the user has a stored token of the given context
  # ("login", or "change:" + the old address).
  defp has_token?(user, context) do
    Repo.get_by(UserToken, user_id: user.id, context: context) != nil
  end

  setup do
    previous = Application.fetch_env!(:artsy_neighbor, Mailer)

    on_exit(fn ->
      Application.put_env(:artsy_neighbor, Mailer, previous)
      Application.delete_env(:artsy_neighbor, :failing_mail_mode)
    end)

    :ok
  end

  # From here on, every email fails in the given way (by default an
  # exit, as on the deployed site before Postmark). Called after the test's users exist: making a
  # user sends an email too (`user_fixture/1` confirms the account
  # through it).
  defp make_mail_fail(mode \\ :exit) do
    Application.put_env(:artsy_neighbor, Mailer, adapter: FailingMailAdapter)
    Application.put_env(:artsy_neighbor, :failing_mail_mode, mode)
  end

  describe "Mailer.send_email/3" do
    for mode <- [:error, :raise, :throw, :exit, :postmark, :timeout] do
      test "a mailer that #{mode}s: {:error, _} and an error line with ids, nothing personal" do
        make_mail_fail(unquote(mode))

        email =
          Swoosh.Email.new(
            to: "someone@example.com",
            from: {"Test", "contact@example.com"},
            subject: "Log in instructions",
            text_body: "Your secret link: http://localhost/users/log-in/SECRET-TOKEN"
          )

        log =
          capture_log(fn ->
            assert {:error, _reason} = Mailer.send_email(email, :login_link, user_id: 7)
          end)

        assert log =~ "[error]"
        assert log =~ "Email login_link (user_id=7) was not sent"
        refute log =~ "SECRET-TOKEN"
        refute log =~ "someone@example.com"
        # Not the subject either: some subjects hold an artist's name.
        refute log =~ "Log in instructions"
      end
    end

    test "a Postmark refusal is logged with Postmark's error code" do
      make_mail_fail(:postmark)

      log =
        capture_log(fn ->
          Mailer.send_email(test_email(), :login_link, user_id: 7)
        end)

      assert log =~ "the mailer returned an error (422, Postmark error 412)"
    end

    test "a network error is logged with its reason" do
      make_mail_fail(:timeout)

      log =
        capture_log(fn ->
          Mailer.send_email(test_email(), :login_link, user_id: 7)
        end)

      assert log =~ "the mailer returned an error (Req.TransportError :timeout)"
    end
  end

  describe "Mailer.may_have_been_sent?/1" do
    test "only after a network error" do
      assert Mailer.may_have_been_sent?(%Req.TransportError{reason: :timeout})
      assert Mailer.may_have_been_sent?(%Req.TransportError{reason: :econnrefused})
      refute Mailer.may_have_been_sent?({422, %{"ErrorCode" => 412}})
      refute Mailer.may_have_been_sent?({:exited, :noproc})
    end
  end

  describe "registration" do
    test "the account is created and the page says the email couldn't be sent", %{conn: conn} do
      make_mail_fail()
      {:ok, lv, _html} = live(conn, ~p"/users/register")
      email = unique_user_email()

      log =
        capture_log(fn ->
          {:ok, _lv, html} =
            lv
            |> form("#registration_form", user: valid_user_attributes(email: email))
            |> render_submit()
            |> follow_redirect(conn, ~p"/users/log-in")

          assert html =~ "Your account was created, but we couldn&#39;t send the email"
          refute html =~ "An email was sent to"
        end)

      assert %User{confirmed_at: nil} = user = Accounts.get_user_by_email(email)
      # The link was never sent, so its token is gone too.
      refute has_token?(user, "login")
      assert log =~ "Email confirmation_link (user_id=#{user.id}) was not sent"
      refute log =~ "/users/log-in/"
    end
  end

  describe "log in with email" do
    test "an existing account gets the same message as an unknown address", %{conn: conn} do
      user = user_fixture()
      make_mail_fail()
      {:ok, lv, _html} = live(conn, ~p"/users/log-in")

      log =
        capture_log(fn ->
          {:ok, _lv, html} =
            lv
            |> form("#login_form_magic", user: %{email: user.email})
            |> render_submit()
            |> follow_redirect(conn, ~p"/users/log-in")

          assert html =~ "If your email is in our system"
        end)

      refute has_token?(user, "login")
      assert log =~ "Email login_link (user_id=#{user.id}) was not sent"
      refute log =~ "/users/log-in/"
    end

    test "after a network error the link's token stays: the email may have arrived" do
      user = user_fixture()
      make_mail_fail(:timeout)

      capture_log(fn ->
        assert {:error, %Req.TransportError{}} =
                 Accounts.deliver_login_instructions(user, fn token ->
                   "/users/log-in/#{token}"
                 end)
      end)

      assert has_token?(user, "login")
    end

    test "after Postmark refused the email the link's token is deleted" do
      user = user_fixture()
      make_mail_fail(:postmark)

      capture_log(fn ->
        assert {:error, {422, _refusal}} =
                 Accounts.deliver_login_instructions(user, fn token ->
                   "/users/log-in/#{token}"
                 end)
      end)

      refute has_token?(user, "login")
    end
  end

  describe "changing the email in settings" do
    test "says the email couldn't be sent and leaves the address unchanged", %{conn: conn} do
      user = user_fixture()
      conn = log_in_user(conn, user)
      make_mail_fail()
      {:ok, lv, _html} = live(conn, ~p"/users/settings")

      log =
        capture_log(fn ->
          html =
            lv
            |> form("#email_form", %{"user" => %{"email" => unique_user_email()}})
            |> render_submit()

          assert html =~ "We couldn&#39;t send the email to confirm the new address"
          assert html =~ "your email address was not changed"
          refute html =~ "A link to confirm your email change has been sent"
        end)

      assert Accounts.get_user_by_email(user.email)
      refute has_token?(user, "change:#{user.email}")
      assert log =~ "Email change_email_link (user_id=#{user.id}) was not sent"
      refute log =~ "/users/settings/confirm-email/"
    end

    # Rate limit (RateLimit, :email_change): only emails sent count, so
    # failed tries never end in "you've asked for several emails".
    test "tries whose email couldn't be sent don't count towards the limit", %{conn: conn} do
      user = user_fixture()
      conn = log_in_user(conn, user)
      make_mail_fail()
      {:ok, lv, _html} = live(conn, ~p"/users/settings")

      {:email_change, :user, how_many, _window} =
        Enum.find(ArtsyNeighbor.RateLimit.limits(), fn {action, _per, _n, _w} ->
          action == :email_change
        end)

      capture_log(fn ->
        for _try <- 1..(how_many + 2) do
          html =
            lv
            |> form("#email_form", %{"user" => %{"email" => unique_user_email()}})
            |> render_submit()

          assert html =~ "We couldn&#39;t send the email to confirm the new address"
          refute html =~ "several confirmation emails"
        end
      end)
    end
  end

  describe "completing a pickup" do
    test "the order is completed although neither review email goes out" do
      buyer = user_fixture()
      artist = artist_fixture()
      product = product_fixture(artist_id: artist.id)
      {:ok, conversation} = Conversations.find_or_create_conversation(buyer.id, artist.id)

      {:ok, order} =
        Orders.create_order(Scope.for_user(buyer), conversation, [
          %{product: product, quantity: 1}
        ])

      vendor_scope = Scope.for_user(Repo.get!(User, artist.user_id))
      {:ok, _confirmed} = Orders.confirm_order(vendor_scope, order)
      confirmed = Orders.get_order!(order.id)
      make_mail_fail()

      log =
        capture_log(fn ->
          assert {:ok, completed} =
                   Orders.complete_pickup(
                     Scope.for_user(buyer),
                     confirmed,
                     confirmed.complete_token
                   )

          assert completed.status == :completed
        end)

      assert Orders.get_order!(order.id).status == :completed
      # One error line per review email: the buyer's and the vendor's,
      # each with the order's id but not the artist's name (it's in the
      # buyer's subject line).
      assert log =~ "Email review_request_buyer (order_id=#{order.id}) was not sent"
      assert log =~ "Email review_request_vendor (order_id=#{order.id}) was not sent"
      refute log =~ confirmed.artist_name
      refute log =~ "/review/"
    end
  end

  describe "the dev mailbox notice on the log-in page" do
    # The deployed site uses the local adapter too (no real mail yet),
    # but has no /dev/mailbox, so the notice and its link would be dead.
    test "is shown only where the mailbox page exists", %{conn: conn} do
      previous_dev_routes = Application.get_env(:artsy_neighbor, :dev_routes)

      on_exit(fn ->
        Application.put_env(:artsy_neighbor, :dev_routes, previous_dev_routes)
      end)

      Application.put_env(:artsy_neighbor, Mailer, adapter: Swoosh.Adapters.Local)

      Application.put_env(:artsy_neighbor, :dev_routes, false)
      {:ok, _lv, html} = live(conn, ~p"/users/log-in")
      refute html =~ "You are running the local mail adapter"

      Application.put_env(:artsy_neighbor, :dev_routes, true)
      {:ok, _lv, html} = live(conn, ~p"/users/log-in")
      assert html =~ "You are running the local mail adapter"
    end
  end
end
