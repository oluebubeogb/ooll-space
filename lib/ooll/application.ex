defmodule Ooll.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      OollWeb.Telemetry,
      Ooll.Repo,
      {DNSCluster, query: Application.get_env(:ooll, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: Ooll.PubSub},
      OollWeb.Presence,
      {Registry, keys: :unique, name: Ooll.MeetingParticipants},
      {DynamicSupervisor, strategy: :one_for_one, name: Ooll.MeetingParticipantsSupervisor},
      {Ooll.RateLimit, clean_period: :timer.minutes(5)},
      {Oban, Application.fetch_env!(:ooll, Oban)},
      {Task, &Ooll.Application.bootstrap/0},
      OollWeb.Endpoint
    ]

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Ooll.Supervisor]
    Supervisor.start_link(children, opts)
  end

  @doc false
  # Keep the genre taxonomy in sync with code on every boot.
  def bootstrap do
    if Application.get_env(:ooll, :bootstrap_taxonomy, true) do
      try do
        Ooll.Genres.Taxonomy.upsert_all()
      rescue
        e ->
          require(Logger) && Logger.warning("taxonomy bootstrap skipped: #{Exception.message(e)}")
      end
    end
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    OollWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
