defmodule ArtsyNeighborWeb.ConnCase do
  @moduledoc """
  This module defines the test case to be used by
  tests that require setting up a connection.

  Such tests rely on `Phoenix.ConnTest` and also
  import other functionality to make it easier
  to build common data structures and query the data layer.

  Finally, if the test case interacts with the database,
  we enable the SQL sandbox, so changes done to the database
  are reverted at the end of every test. If you are using
  PostgreSQL, you can even run database tests asynchronously
  by setting `use ArtsyNeighborWeb.ConnCase, async: true`, although
  this option is not recommended for other databases.
  """

  use ExUnit.CaseTemplate

  using do
    quote do
      # The default endpoint for testing
      @endpoint ArtsyNeighborWeb.Endpoint

      use ArtsyNeighborWeb, :verified_routes

      # Import conveniences for testing with connections
      import Plug.Conn
      import Phoenix.ConnTest
      import ArtsyNeighborWeb.ConnCase
    end
  end

  setup tags do
    ArtsyNeighbor.DataCase.setup_sandbox(tags)

    # Each test gets its own IP address. The rate limits count per IP
    # (ArtsyNeighbor.RateLimit) and their counts are shared by all the
    # tests running at once, so with one address for all, the tests
    # would use up each other's limits.
    conn = %{Phoenix.ConnTest.build_conn() | remote_ip: unique_ip()}

    {:ok, conn: conn}
  end

  @doc "A different IPv4 address (in 10.x.x.x) each time it's called."
  def unique_ip do
    n = System.unique_integer([:positive])
    {10, rem(div(n, 65_536), 256), rem(div(n, 256), 256), rem(n, 256)}
  end

  @doc """
  Setup helper that registers and logs in users.

      setup :register_and_log_in_user

  It stores an updated connection and a registered user in the
  test context.
  """
  def register_and_log_in_user(%{conn: conn} = context) do
    user = ArtsyNeighbor.AccountsFixtures.user_fixture()
    scope = ArtsyNeighbor.Accounts.Scope.for_user(user)

    opts =
      context
      |> Map.take([:token_authenticated_at])
      |> Enum.into([])

    %{conn: log_in_user(conn, user, opts), user: user, scope: scope}
  end

  @doc """
  Logs the given `user` into the `conn`.

  It returns an updated `conn`.
  """
  def log_in_user(conn, user, opts \\ []) do
    token = ArtsyNeighbor.Accounts.generate_user_session_token(user)

    maybe_set_token_authenticated_at(token, opts[:token_authenticated_at])

    conn
    |> Phoenix.ConnTest.init_test_session(%{})
    |> Plug.Conn.put_session(:user_token, token)
  end

  defp maybe_set_token_authenticated_at(_token, nil), do: nil

  defp maybe_set_token_authenticated_at(token, authenticated_at) do
    ArtsyNeighbor.AccountsFixtures.override_token_authenticated_at(token, authenticated_at)
  end
end
