defmodule ArtsyNeighborWeb.Plugs.ClientIp do
  @moduledoc """
  Works out the visitor's internet address (IP), for the rate limits
  counted per IP (`ArtsyNeighbor.RateLimit`).

  **Where the address comes from.** On Fly every request reaches us
  through Fly's proxy, so the connection's own address
  (`conn.remote_ip`) is the proxy's, the same for everyone. Fly puts
  the visitor's address in the `Fly-Client-IP` request header. We
  read that header only where this config says so (set in
  `config/runtime.exs` for prod):

      config :artsy_neighbor, :client_ip_header, "fly-client-ip"

  Elsewhere (dev, test) there is no proxy, and the header is ignored,
  since then anyone could send it with any address in it.

  **How pages get it.** This plug runs in the `:browser` pipeline. It
  puts the address in `conn.assigns.client_ip` (for controllers) and
  in the session under `"client_ip"`. LiveViews can't read request
  headers once connected, so they read it from the session with
  `from_session/1`. The session cookie is signed, so a visitor can't
  change the address in it.
  """

  @behaviour Plug

  import Plug.Conn

  @session_key "client_ip"

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    header = Application.get_env(:artsy_neighbor, :client_ip_header)
    ip = from_conn(conn, header)

    conn = assign(conn, :client_ip, ip)

    # Written only when it changed, so the session cookie isn't sent
    # again with every page for nothing.
    if get_session(conn, @session_key) == ip do
      conn
    else
      put_session(conn, @session_key, ip)
    end
  end

  @doc """
  The visitor's address as text, e.g. `"203.0.113.7"`. From `header`
  when it is given and holds an address, otherwise the connection's
  own address.
  """
  def from_conn(conn, header) do
    from_header =
      if header do
        conn |> get_req_header(header) |> List.first() |> parse_address()
      end

    case from_header do
      nil -> address_text(conn.remote_ip)
      address -> address_text(address)
    end
  end

  @doc """
  The address this plug kept in the session, for a LiveView's `mount`,
  or `nil` when it isn't there: a page opened before this plug existed
  (its cookie is older), or a connection made without the cookie. The
  page then asks the visitor to reload it (`reload_message/0`) rather
  than count them with everyone else whose address is missing; loading
  the page again goes through this plug.
  """
  def from_session(session) do
    case session do
      %{@session_key => ip} when is_binary(ip) -> ip
      _other -> nil
    end
  end

  @doc "What a page says when it doesn't know the visitor's address."
  def reload_message do
    "Something on this page is out of date. Please reload the page and try again."
  end

  defp parse_address(nil), do: nil

  defp parse_address(text) do
    case :inet.parse_strict_address(String.to_charlist(String.trim(text))) do
      {:ok, address} -> address
      {:error, _reason} -> nil
    end
  end

  defp address_text(address), do: address |> :inet.ntoa() |> to_string()
end
