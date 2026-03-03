defmodule Flashi.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      FlashiWeb.Telemetry,
      Flashi.Repo,
      {DNSCluster, query: Application.get_env(:flashi, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: Flashi.PubSub},
      FlashiWeb.Presence,
      Flashi.RateLimiter,
      # Start the Finch HTTP client for sending emails
      {Finch, name: Flashi.Finch},
      {Oban, Application.fetch_env!(:flashi, Oban)},
      # Start a worker by calling: Flashi.Worker.start_link(arg)
      # {Flashi.Worker, arg},
      # Start to serve requests, typically the last entry
      FlashiWeb.Endpoint
    ]

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Flashi.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    FlashiWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
