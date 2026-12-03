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
  import ArtsyNeighbor.ArtistsFixtures
  import ArtsyNeighbor.ProductsFixtures
  import ArtsyNeighborWeb.PhotoUploadHelpers
  import Ecto.Query

  alias ArtsyNeighbor.Accounts
  alias ArtsyNeighbor.Accounts.UserToken
  alias ArtsyNeighbor.Conversations
  alias ArtsyNeighbor.Conversations.Conversation
  alias ArtsyNeighbor.Conversations.ConversationEvent
  alias ArtsyNeighbor.Orders.Order
  alias ArtsyNeighbor.Reviews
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

  describe "messages" do
    setup %{conn: conn} do
      buyer = user_fixture()
      artist = artist_fixture()
      {:ok, conversation} = Conversations.find_or_create_conversation(buyer.id, artist.id)
      %{conn: log_in_user(conn, buyer), buyer: buyer, conversation: conversation}
    end

    defp post_message(lv, body) do
      lv
      |> form("form[phx-submit='post_msg']", %{"conversation_event" => %{"body" => body}})
      |> render_submit()
    end

    defp messages_in(conversation) do
      Repo.aggregate(
        from(e in ConversationEvent,
          where: e.conversation_id == ^conversation.id and e.event_type == :message
        ),
        :count
      )
    end

    test "the page counts messages sent, not tries with a mistake; once full, nothing is sent",
         %{conn: conn, buyer: buyer, conversation: conversation} do
      # All but one of the messages allowed per minute.
      fill(:message, how_many_per_minute(:message) - 1, fn -> [user: buyer.id] end)

      {:ok, lv, _html} = live(conn, ~p"/messages/#{conversation.id}")

      # An empty message isn't sent, and doesn't count.
      post_message(lv, "")
      assert messages_in(conversation) == 0

      log = capture_log(fn -> post_message(lv, "The last one allowed") end)
      assert log =~ "Rate limit reached: message"
      assert messages_in(conversation) == 1

      html = post_message(lv, "One too many")
      assert html =~ "You&#39;ve sent a lot of messages in a short while."
      assert html =~ "Your message is still in the box"
      assert messages_in(conversation) == 1
    end

    test "once a message goes through, the notice about a refused one goes away",
         %{conn: conn, buyer: buyer, conversation: conversation} do
      fill(:message, how_many_per_minute(:message), fn -> [user: buyer.id] end)
      {:ok, lv, _html} = live(conn, ~p"/messages/#{conversation.id}")

      assert post_message(lv, "Refused") =~ "Your message is still in the box"

      # The minute is over.
      RateLimit.reset(:message, user: buyer.id)

      html = post_message(lv, "Sent at last")
      refute html =~ "Your message is still in the box"
      assert messages_in(conversation) == 1
    end
  end

  describe "order changes" do
    test "once full, a pick-up can't be cancelled over and over", %{conn: conn} do
      buyer = user_fixture()
      order = ArtsyNeighbor.OrdersFixtures.order_fixture(%{buyer_id: buyer.id})
      conn = log_in_user(conn, buyer)

      fill(:order_change, how_many(:order_change, :user), fn -> [user: buyer.id] end)

      {:ok, lv, _html} = live(conn, ~p"/messages/#{order.conversation_id}")
      html = render_click(lv, "cancel_pickup", %{"id" => to_string(order.id)})

      assert html =~ "You&#39;ve changed orders many times in a short while."
    end
  end

  describe "new conversations" do
    setup %{conn: conn} do
      buyer = user_fixture()
      %{conn: log_in_user(conn, buyer), buyer: buyer}
    end

    defp conversation_between(buyer, artist_id) do
      Repo.get_by(Conversation, buyer_id: buyer.id, artist_id: artist_id)
    end

    test "once full, Send message on an artist's page starts none; an existing one still opens",
         %{conn: conn, buyer: buyer} do
      known_artist = artist_fixture()
      {:ok, existing} = Conversations.find_or_create_conversation(buyer.id, known_artist.id)
      new_artist = artist_fixture()

      fill(:new_conversation, how_many(:new_conversation, :user), fn -> [user: buyer.id] end)

      {:ok, view, _html} = live(conn, ~p"/artists/#{new_artist.id}/contact")
      html = render_click(view, "message_artist", %{})

      assert html =~ "You&#39;ve started a lot of new conversations in a short while."
      refute conversation_between(buyer, new_artist.id)

      {:ok, view, _html} = live(conn, ~p"/artists/#{known_artist.id}/contact")
      path = "/messages/#{existing.id}"
      assert {:error, {:live_redirect, %{to: ^path}}} = render_click(view, "message_artist", %{})
    end

    test "opening an existing conversation doesn't count", %{conn: conn, buyer: buyer} do
      known_artist = artist_fixture()
      {:ok, _existing} = Conversations.find_or_create_conversation(buyer.id, known_artist.id)

      fill(:new_conversation, how_many(:new_conversation, :user) - 1, fn -> [user: buyer.id] end)

      for _visit <- 1..3 do
        {:ok, view, _html} = live(conn, ~p"/artists/#{known_artist.id}/contact")
        assert {:error, {:live_redirect, _}} = render_click(view, "message_artist", %{})
      end

      # The last new one allowed still starts.
      new_artist = artist_fixture()
      {:ok, view, _html} = live(conn, ~p"/artists/#{new_artist.id}/contact")

      capture_log(fn ->
        assert {:error, {:live_redirect, _}} = render_click(view, "message_artist", %{})
      end)

      assert conversation_between(buyer, new_artist.id)
    end

    test "once full, a work's Send message and Request to buy start nothing",
         %{conn: conn, buyer: buyer} do
      product = product_fixture()

      fill(:new_conversation, how_many(:new_conversation, :user), fn -> [user: buyer.id] end)

      {:ok, view, _html} = live(conn, ~p"/products/#{product}")

      assert view |> element("button", "Send message") |> render_click() =~
               "You&#39;ve started a lot of new conversations in a short while."

      assert view |> element("button", "Request to buy") |> render_click() =~
               "You&#39;ve started a lot of new conversations in a short while."

      refute conversation_between(buyer, product.artist_id)
      refute Repo.get_by(Order, buyer_id: buyer.id)
    end
  end

  describe "reports" do
    @reason "This vendor never showed up for the scheduled pickup."

    test "the page counts reports sent; once full, nothing is sent", %{conn: conn} do
      reporter = user_fixture()
      conn = log_in_user(conn, reporter)

      # All but one of the reports allowed.
      fill(:report, how_many(:report, :user) - 1, fn -> [user: reporter.id] end)

      first_artist = artist_fixture()
      {:ok, live, _html} = live(conn, ~p"/flag/vendor/#{first_artist.id}")

      # A reason too short is a mistake: not sent, not counted.
      render_change(live, "form_changed", %{"reason" => "too short"})
      assert render_submit(live, "submit", %{}) =~ "at least 20 characters"

      render_change(live, "form_changed", %{"reason" => @reason})

      log = capture_log(fn -> render_submit(live, "submit", %{}) end)
      assert log =~ "Rate limit reached: report"
      assert [_flag] = Reviews.get_flags_for("vendor", first_artist.id)

      second_artist = artist_fixture()
      {:ok, live, _html} = live(conn, ~p"/flag/vendor/#{second_artist.id}")
      render_change(live, "form_changed", %{"reason" => @reason})
      html = render_submit(live, "submit", %{})

      assert html =~ "You&#39;ve sent several reports in a short while."
      assert Reviews.get_flags_for("vendor", second_artist.id) == []
    end
  end

  describe "photos" do
    @wait 10_000

    setup %{conn: conn} do
      artist = artist_fixture()
      %{conn: log_in_user(conn, Accounts.get_user!(artist.user_id)), artist: artist}
    end

    test "each photo checked counts; over the limit a photo isn't checked and gets Try again",
         %{conn: conn, artist: artist} do
      user_id = artist.user_id

      # All but one of the photos allowed.
      fill(:photo, how_many(:photo, :user) - 1, fn -> [user: user_id] end)

      {:ok, view, _html} = live(conn, ~p"/vendor/products/new")

      log =
        capture_log(fn ->
          pick_photos(view, "#product-form", :images, [
            good_photo("first.jpg"),
            good_photo("second.jpg")
          ])

          wait_for_photo_work(view, @wait)
        end)

      assert log =~ "Rate limit reached: photo"

      # The first was checked; the second wasn't.
      assert has_element?(view, "[id^=photo-entry-]", "Ready ✓")

      assert has_element?(
               view,
               "[id^=photo-entry-]",
               "You've added a lot of photos in a short time, so this one wasn't checked."
             )

      assert has_element?(view, "[id^=photo-entry-] button", "Try again")
    end

    test "Try again after the wait checks the photo (refused tries didn't count)",
         %{conn: conn, artist: artist} do
      user_id = artist.user_id
      fill(:photo, how_many(:photo, :user), fn -> [user: user_id] end)

      {:ok, view, _html} = live(conn, ~p"/vendor/products/new")
      pick_photos(view, "#product-form", :images, [good_photo()])
      wait_for_photo_work(view, @wait)

      # Pressing Try again while still over the limit: refused again.
      view |> element("[id^=photo-entry-] button", "Try again") |> render_click()
      wait_for_photo_work(view, @wait)
      assert has_element?(view, "[id^=photo-entry-]", "so this one wasn't checked")

      # The hour is over.
      RateLimit.reset(:photo, user: user_id)

      capture_log(fn ->
        view |> element("[id^=photo-entry-] button", "Try again") |> render_click()
        wait_for_photo_work(view, @wait)
      end)

      assert has_element?(view, "[id^=photo-entry-]", "Ready ✓")
    end

    test "saving with a photo over the limit gives advice that fits", %{
      conn: conn,
      artist: artist
    } do
      user_id = artist.user_id
      fill(:photo, how_many(:photo, :user), fn -> [user: user_id] end)
      category = ArtsyNeighbor.CategoriesFixtures.category_fixture()

      {:ok, view, _html} = live(conn, ~p"/vendor/products/new")
      pick_photos(view, "#product-form", :images, [good_photo()])

      view
      |> form("#product-form",
        product: %{
          title: "Heron at dusk",
          descr: "A small watercolour of a heron",
          details: "Framed, ready to hang",
          price: "180",
          category_id: category.id
        }
      )
      |> put_submitter("button[value=draft]")
      |> render_submit()

      # (The photo is never checked, so no files are stored to clean up.)
      wait_for_photo_work(view, @wait)

      assert has_element?(view, "#photo-problem", "cat.jpg was NOT saved")

      assert has_element?(
               view,
               "#photo-problem",
               "Press Try again next to it at the time it says."
             )

      refute has_element?(view, "#photo-problem", "or save again")
    end
  end

  # How many messages one may send per minute (the shorter of the two
  # :message lines).
  defp how_many_per_minute(action) do
    {^action, :user, how_many, _window} =
      Enum.find(RateLimit.limits(), fn {name, _per, _how_many, window_ms} ->
        name == action and window_ms == :timer.minutes(1)
      end)

    how_many
  end
end
