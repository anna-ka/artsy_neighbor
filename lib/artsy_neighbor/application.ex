defmodule ArtsyNeighbor.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    # Before anything can open a photo: libvips may use only the readers
    # of the formats we accept (audit S-11). Raises, so the app doesn't
    # start, if libvips can't block the others.
    ArtsyNeighbor.Images.allow_only_accepted_formats()

    children = [
      ArtsyNeighborWeb.Telemetry,
      ArtsyNeighbor.Repo,
      {DNSCluster, query: Application.get_env(:artsy_neighbor, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: ArtsyNeighbor.PubSub},
      # Limits how many photos are processed at the same time.
      ArtsyNeighbor.Images.Limiter,
      # Photos prepared as soon as they're picked wait in a temporary
      # folder per page; this deletes it when the page closes.
      ArtsyNeighbor.Images.PreparedFolders,
      # Runs small background jobs that no page waits for, e.g. deleting
      # the files of deleted photos (Images.delete_files/1).
      {Task.Supervisor, name: ArtsyNeighbor.TaskSupervisor},
      # The counts for the rate limits (ArtsyNeighbor.RateLimit), in
      # memory; finished time windows are cleared every 10 minutes.
      {ArtsyNeighbor.RateLimit.Counter, clean_period: :timer.minutes(10)},
      # Start a worker by calling: ArtsyNeighbor.Worker.start_link(arg)
      # {ArtsyNeighbor.Worker, arg},
      # Start to serve requests, typically the last entry
      ArtsyNeighborWeb.Endpoint
    ]

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: ArtsyNeighbor.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    ArtsyNeighborWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
