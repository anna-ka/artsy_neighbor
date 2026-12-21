defmodule ArtsyNeighborWeb.UserLive.LoginTest do
  use ArtsyNeighborWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ArtsyNeighbor.AccountsFixtures

  describe "login page" do
    test "renders login page", %{conn: conn} do
      {:ok, _lv, html} = live(conn, ~p"/users/log-in")

      assert html =~ "Log in"
      assert html =~ "Register"
      assert html =~ "Log in with email"
    end
  end

  describe "user login - magic link" do
    test "sends magic link email when user exists", %{conn: conn} do
      user = user_fixture()

      {:ok, lv, _html} = live(conn, ~p"/users/log-in")

      {:ok, _lv, html} =
        form(lv, "#login_form_magic", user: %{email: user.email})
        |> render_submit()
        |> follow_redirect(conn, ~p"/users/log-in")

      assert html =~ "If your email is in our system"

      assert ArtsyNeighbor.Repo.get_by!(ArtsyNeighbor.Accounts.UserToken, user_id: user.id).context ==
               "login"
    end

    test "sends nothing to a suspended user, and says the usual", %{conn: conn} do
      user = user_fixture()

      {:ok, _} =
        user
        |> ArtsyNeighbor.Accounts.User.status_changeset(%{status: :suspended})
        |> ArtsyNeighbor.Repo.update()

      {:ok, lv, _html} = live(conn, ~p"/users/log-in")

      {:ok, _lv, html} =
        form(lv, "#login_form_magic", user: %{email: user.email})
        |> render_submit()
        |> follow_redirect(conn, ~p"/users/log-in")

      assert html =~ "If your email is in our system"
      refute ArtsyNeighbor.Repo.get_by(ArtsyNeighbor.Accounts.UserToken, user_id: user.id)
    end

    test "does not disclose if user is registered", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/log-in")

      {:ok, _lv, html} =
        form(lv, "#login_form_magic", user: %{email: "idonotexist@example.com"})
        |> render_submit()
        |> follow_redirect(conn, ~p"/users/log-in")

      assert html =~ "If your email is in our system"
    end
  end

  describe "user login - password" do
    test "redirects if user logs in with valid credentials", %{conn: conn} do
      user = user_fixture() |> set_password()

      {:ok, lv, _html} = live(conn, ~p"/users/log-in")

      form =
        form(lv, "#login_form_password",
          user: %{email: user.email, password: valid_user_password(), remember_me: true}
        )

      conn = submit_form(form, conn)

      assert redirected_to(conn) == ~p"/"
    end

    test "redirects to login page with a flash error if credentials are invalid", %{
      conn: conn
    } do
      {:ok, lv, _html} = live(conn, ~p"/users/log-in")

      form =
        form(lv, "#login_form_password", user: %{email: "test@email.com", password: "123456"})

      render_submit(form, %{user: %{remember_me: true}})

      conn = follow_trigger_action(form, conn)
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == "Invalid email or password"
      assert redirected_to(conn) == ~p"/users/log-in"
    end
  end

  describe "a username or nothing typed instead of the email" do
    @username_message "Please type your email address here, not your username."

    test "the password form says to type the email, and isn't sent", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/log-in")

      html =
        form(lv, "#login_form_password", user: %{email: "anna3", password: "123456"})
        |> render_submit()

      assert html =~ @username_message
      # The typed name stays in the box, the password doesn't.
      assert has_element?(lv, "#login_form_password input[name='user[email]'][value='anna3']")
      refute html =~ "123456"
      # Not handed on to the controller (phx-trigger-action).
      refute has_element?(lv, "#login_form_password[phx-trigger-action]")
      # Only under the box of the form that was sent.
      refute has_element?(lv, "#login_form_magic", @username_message)
    end

    test "the log-in link form says the same and sends nothing", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/log-in")

      html =
        form(lv, "#login_form_magic", user: %{email: "anna3"})
        |> render_submit()

      assert html =~ @username_message
      refute html =~ "If your email is in our system"
      refute has_element?(lv, "#login_form_password", @username_message)
    end

    test "the message goes away once the address is fixed, also if sending is refused",
         %{conn: conn} do
      # Use up this address's limit of log-in emails (from other IPs).
      email = "limited-#{System.unique_integer([:positive])}@example.com"

      for n <- 1..10 do
        ArtsyNeighbor.RateLimit.check(:login_link, address: email, ip: "10.9.8.#{n}")
      end

      {:ok, lv, _html} = live(conn, ~p"/users/log-in")

      form(lv, "#login_form_magic", user: %{email: "anna3"}) |> render_submit()
      assert has_element?(lv, "#login_form_magic", @username_message)

      html = form(lv, "#login_form_magic", user: %{email: email}) |> render_submit()

      refute html =~ "If your email is in our system"
      refute has_element?(lv, "#login_form_magic", @username_message)
    end

    test "an empty box asks for the email", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/log-in")

      html =
        form(lv, "#login_form_password", user: %{email: "  ", password: "123456"})
        |> render_submit()

      assert html =~ "Please type your email address."
      refute has_element?(lv, "#login_form_password[phx-trigger-action]")
    end
  end

  describe "login navigation" do
    test "redirects to registration page when the Register button is clicked", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/log-in")

      {:ok, _login_live, login_html} =
        lv
        |> element("main a", "Sign up")
        |> render_click()
        |> follow_redirect(conn, ~p"/users/register")

      assert login_html =~ "Register"
    end
  end

  describe "re-authentication (sudo mode)" do
    setup %{conn: conn} do
      user = user_fixture()
      %{user: user, conn: log_in_user(conn, user)}
    end

    test "shows login page with email filled in", %{conn: conn, user: user} do
      {:ok, _lv, html} = live(conn, ~p"/users/log-in")

      assert html =~ "You need to reauthenticate"
      refute html =~ "Register"
      assert html =~ "Log in with email"

      assert html =~
               ~s(<input type="email" name="user[email]" id="login_form_magic_email" value="#{user.email}")
    end
  end
end
