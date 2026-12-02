defmodule ArtsyNeighborWeb.Plugs.ClientIpTest do
  use ArtsyNeighborWeb.ConnCase, async: true

  alias ArtsyNeighborWeb.Plugs.ClientIp

  defp conn_from(remote_ip, headers) do
    conn = %{build_conn() | remote_ip: remote_ip}

    Enum.reduce(headers, conn, fn {name, value}, conn ->
      put_req_header(conn, name, value)
    end)
  end

  describe "from_conn/2" do
    test "without a trusted header, the connection's own address" do
      conn = conn_from({203, 0, 113, 7}, [{"fly-client-ip", "198.51.100.1"}])

      # dev and test: the header is ignored, anyone could send it
      assert ClientIp.from_conn(conn, nil) == "203.0.113.7"
    end

    test "with a trusted header, the address in it" do
      conn = conn_from({172, 16, 0, 1}, [{"fly-client-ip", "198.51.100.1"}])
      assert ClientIp.from_conn(conn, "fly-client-ip") == "198.51.100.1"

      conn = conn_from({172, 16, 0, 1}, [{"fly-client-ip", "2001:db8::1"}])
      assert ClientIp.from_conn(conn, "fly-client-ip") == "2001:db8::1"
    end

    test "a missing header, or one without an address, falls back to the connection's" do
      conn = conn_from({172, 16, 0, 1}, [])
      assert ClientIp.from_conn(conn, "fly-client-ip") == "172.16.0.1"

      conn = conn_from({172, 16, 0, 1}, [{"fly-client-ip", "not an address"}])
      assert ClientIp.from_conn(conn, "fly-client-ip") == "172.16.0.1"

      conn = conn_from({172, 16, 0, 1}, [{"fly-client-ip", "1.2.3.4, 5.6.7.8"}])
      assert ClientIp.from_conn(conn, "fly-client-ip") == "172.16.0.1"
    end
  end

  describe "the plug" do
    test "keeps the address in the assigns and the session", %{conn: conn} do
      conn = %{conn | remote_ip: {203, 0, 113, 9}} |> get(~p"/")

      assert conn.assigns.client_ip == "203.0.113.9"
      assert get_session(conn, "client_ip") == "203.0.113.9"
    end
  end

  describe "from_session/1" do
    test "the address the plug kept, or nil (the page then asks for a reload)" do
      assert ClientIp.from_session(%{"client_ip" => "203.0.113.9"}) == "203.0.113.9"
      assert ClientIp.from_session(%{}) == nil
      assert ClientIp.from_session(%{"client_ip" => 42}) == nil
    end
  end
end
