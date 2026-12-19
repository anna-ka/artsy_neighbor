defmodule ArtsyNeighborWeb.Plugs.SitePassword do
  @moduledoc """
  One shared username and password in front of the whole site, for the
  private deployment (only the developer and invited testers).

  This is the browser's built-in login box ("HTTP basic auth"), not the
  site's own user accounts. It runs in the endpoint, before static files
  and the router, so no page, image or stylesheet is served without it.

  Turned on by this config (set in `config/runtime.exs` for prod from the
  `SITE_USERNAME` and `SITE_PASSWORD` secrets):

      config :artsy_neighbor, :site_password,
        username: "...",
        password: "..."

  When it isn't set (dev and test), every request passes through.

  Every refused request is logged (`log_refusal/1`), to find out why
  iPhone Safari asks for the password again on log in and log out
  (NOTES, first round, step 2). Never the password itself.
  """

  @behaviour Plug

  require Logger

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    case Application.get_env(:artsy_neighbor, :site_password) do
      nil ->
        conn

      credentials ->
        # Plug.BasicAuth compares the password in constant time and, when it
        # is missing or wrong, answers 401 and stops the request here.
        checked_conn =
          Plug.BasicAuth.basic_auth(conn,
            username: Keyword.fetch!(credentials, :username),
            password: Keyword.fetch!(credentials, :password),
            realm: ArtsyNeighbor.platform_name() <> " (private)"
          )

        if checked_conn.halted do
          log_refusal(conn)
        end

        checked_conn
    end
  end

  # One line per refused request, for example:
  #
  #   Site password asked: GET / (password sent: no, came from
  #   /users/settings, loading: document, device: iPhone)
  #
  # "password sent: no" means the browser didn't send the remembered
  # password (the box then shows); "yes" means it sent a wrong one.
  # "loading" is what the browser was fetching (document = a whole page,
  # image, style, script, empty = a form or script request). The paths
  # leave out query strings and hide long parts like log-in link tokens.
  defp log_refusal(conn) do
    password_sent =
      case Plug.Conn.get_req_header(conn, "authorization") do
        [] -> "no"
        _ -> "yes"
      end

    came_from =
      case Plug.Conn.get_req_header(conn, "referer") do
        [referer | _] -> referer |> URI.parse() |> Map.get(:path) |> safe_path()
        [] -> "nowhere"
      end

    loading =
      case Plug.Conn.get_req_header(conn, "sec-fetch-dest") do
        [dest | _] -> dest
        [] -> "unknown"
      end

    Logger.info(
      "Site password asked: #{conn.method} #{safe_path(conn.request_path)} " <>
        "(password sent: #{password_sent}, came from #{came_from}, " <>
        "loading: #{loading}, device: #{device(conn)})"
    )
  end

  # A path with every long part (a log-in link's token, say) hidden.
  defp safe_path(nil), do: "/"

  defp safe_path(path) do
    path
    |> String.split("/")
    |> Enum.map(fn part -> if String.length(part) > 20, do: "[hidden]", else: part end)
    |> Enum.join("/")
  end

  # Just the kind of device, from the browser's description of itself.
  defp device(conn) do
    user_agent =
      case Plug.Conn.get_req_header(conn, "user-agent") do
        [agent | _] -> agent
        [] -> ""
      end

    cond do
      String.contains?(user_agent, "iPhone") -> "iPhone"
      String.contains?(user_agent, "iPad") -> "iPad"
      String.contains?(user_agent, "Android") -> "Android"
      String.contains?(user_agent, "Macintosh") -> "Mac"
      String.contains?(user_agent, "Windows") -> "Windows"
      true -> "other"
    end
  end
end
