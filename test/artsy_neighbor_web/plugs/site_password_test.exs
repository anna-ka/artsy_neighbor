defmodule ArtsyNeighborWeb.Plugs.SitePasswordTest do
  # Not async: these tests switch the password on for the whole app, which
  # would make other tests running at the same time get 401 answers.
  use ArtsyNeighborWeb.ConnCase, async: false

  import ExUnit.CaptureLog

  @image "/images/site/logo-draft.png"

  describe "when no site password is configured (dev and test)" do
    test "pages and files are served as usual", %{conn: conn} do
      assert conn |> get(~p"/") |> html_response(200)
      assert get(build_conn(), @image).status == 200
    end
  end

  describe "when a site password is configured (the private deployment)" do
    setup do
      Application.put_env(:artsy_neighbor, :site_password,
        username: "tester",
        password: "right-password"
      )

      on_exit(fn -> Application.delete_env(:artsy_neighbor, :site_password) end)
    end

    test "a page asks for the password", %{conn: conn} do
      conn = get(conn, ~p"/")

      assert conn.status == 401

      assert get_resp_header(conn, "www-authenticate") ==
               ["Basic realm=\"LocalPalette (private)\""]
    end

    test "an image asks for the password too", %{conn: conn} do
      assert get(conn, @image).status == 401
    end

    test "a wrong password is refused", %{conn: conn} do
      conn =
        conn
        |> with_site_login("tester", "wrong-password")
        |> get(~p"/")

      assert conn.status == 401
    end

    test "the right username and password let pages and files through", %{conn: conn} do
      assert conn
             |> with_site_login("tester", "right-password")
             |> get(~p"/")
             |> html_response(200)

      image_conn = build_conn() |> with_site_login("tester", "right-password") |> get(@image)
      assert image_conn.status == 200
    end
  end

  describe "the log line for a refused request" do
    setup do
      # Tests log only warnings; the line is :info, as on the live site.
      # (This file isn't async, so lowering it for a moment is safe.)
      previous_level = Logger.level()
      Logger.configure(level: :info)
      on_exit(fn -> Logger.configure(level: previous_level) end)

      Application.put_env(:artsy_neighbor, :site_password,
        username: "tester",
        password: "right-password"
      )

      on_exit(fn -> Application.delete_env(:artsy_neighbor, :site_password) end)
    end

    test "says what was asked for and whether a password came, never the password",
         %{conn: conn} do
      log =
        capture_log(fn ->
          conn
          |> with_site_login("tester", "wrong-password")
          |> put_req_header("referer", "https://localpalette.ca/users/settings?x=1")
          |> put_req_header("sec-fetch-dest", "document")
          |> put_req_header(
            "user-agent",
            "Mozilla/5.0 (iPhone; CPU iPhone OS 26_1 like Mac OS X) Safari/604.1"
          )
          |> get(~p"/")
        end)

      assert log =~
               "Site password asked: GET / (password sent: yes, came from " <>
                 "/users/settings, loading: document, device: iPhone)"

      refute log =~ "wrong-password"
      refute log =~ "x=1"
    end

    test "hides a log-in link's token", %{conn: conn} do
      token = String.duplicate("a", 43)

      log =
        capture_log(fn ->
          get(conn, "/users/log-in/" <> token)
        end)

      assert log =~ "GET /users/log-in/[hidden] (password sent: no, came from nowhere"
      refute log =~ token
    end

    test "nothing is logged when the password is right", %{conn: conn} do
      log =
        capture_log(fn ->
          conn |> with_site_login("tester", "right-password") |> get(~p"/")
        end)

      refute log =~ "Site password asked"
    end
  end

  # What the browser sends after the visitor fills in its login box.
  defp with_site_login(conn, username, password) do
    put_req_header(conn, "authorization", Plug.BasicAuth.encode_basic_auth(username, password))
  end
end
