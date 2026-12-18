defmodule ArtsyNeighborWeb.Plugs.CanonicalHostTest do
  # Not async: these tests switch the redirect on for the whole app, which
  # would send other tests running at the same time elsewhere.
  use ArtsyNeighborWeb.ConnCase, async: false

  describe "when no canonical host is configured (dev and test)" do
    test "pages are served on any address", %{conn: conn} do
      assert conn |> get("http://some-other-address.test/") |> html_response(200)
    end
  end

  describe "when a canonical host is configured (on Fly)" do
    setup do
      Application.put_env(:artsy_neighbor, :canonical_host, "localpalette.ca")
      on_exit(fn -> Application.delete_env(:artsy_neighbor, :canonical_host) end)
    end

    test "the site's own address is served as usual", %{conn: conn} do
      assert conn |> get("https://localpalette.ca/") |> html_response(200)
    end

    test "www. is sent on to the same page on the site's own address", %{conn: conn} do
      conn = get(conn, "https://www.localpalette.ca/artists?page=2")

      assert conn.status == 301
      assert get_resp_header(conn, "location") == ["https://localpalette.ca/artists?page=2"]
    end

    test "Fly's own address is sent on too", %{conn: conn} do
      conn = get(conn, "https://an-preview-g3ukxp.fly.dev/users/log-in")

      assert conn.status == 301
      assert get_resp_header(conn, "location") == ["https://localpalette.ca/users/log-in"]
    end

    test "it sends the visitor on before the site password asks", %{conn: conn} do
      Application.put_env(:artsy_neighbor, :site_password,
        username: "tester",
        password: "right-password"
      )

      on_exit(fn -> Application.delete_env(:artsy_neighbor, :site_password) end)

      assert get(conn, "https://www.localpalette.ca/").status == 301
      assert get(build_conn(), "https://localpalette.ca/").status == 401
    end
  end
end
