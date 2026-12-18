defmodule ArtsyNeighborWeb.Plugs.CanonicalHost do
  @moduledoc """
  Sends every visitor to the site's one address.

  The app answers on several addresses: `localpalette.ca`,
  `www.localpalette.ca` and Fly's own `an-preview-g3ukxp.fly.dev`.
  A request to any address other than the site's own gets a
  "moved permanently" answer (301) to the same page on the site's own
  address. Reasons:

  - Live pages only accept connections from the site's own address
    (Phoenix's origin check), so on another address forms and messages
    wouldn't work.
  - The browser remembers the site password and the log-in per
    address; with one address, visitors type them once.

  It runs in the endpoint before the site password, so the visitor is
  sent on before being asked for it.

  Turned on by this config (set in `config/runtime.exs` for prod from
  `PHX_HOST`, see `docs/deploy.md` §4.7):

      config :artsy_neighbor, :canonical_host, "localpalette.ca"

  When it isn't set (dev and test), every request passes through.

  The answer is always 301, also for a form that is sent (POST): the
  browser then asks for the new address without the form's contents.
  That can only happen to a page opened on the other address before
  the redirect existed, and no other answer would save the form: the
  log-in and its form token belong to the address the page came from,
  so the site's own address would refuse the form anyway.
  """

  @behaviour Plug

  import Plug.Conn

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    case Application.get_env(:artsy_neighbor, :canonical_host) do
      nil ->
        conn

      host when conn.host == host ->
        conn

      host ->
        conn
        |> put_resp_header("location", address_on(host, conn))
        |> send_resp(301, "")
        |> halt()
    end
  end

  # The same page (path and query) on the site's own address.
  defp address_on(host, conn) do
    case conn.query_string do
      "" -> "https://" <> host <> conn.request_path
      query -> "https://" <> host <> conn.request_path <> "?" <> query
    end
  end
end
