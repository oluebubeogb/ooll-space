defmodule Ooll.Release do
  @moduledoc """
  Tasks run inside the release (no Mix):

      bin/ooll eval "Ooll.Release.migrate()"
      bin/ooll eval "Ooll.Release.make_admin(\"you@example.com\")"
      bin/ooll rpc  "Ooll.Release.seed_demo()"   # on the running container
  """
  @app :ooll
  require Logger

  def migrate do
    load_app()

    for repo <- repos() do
      {:ok, _, _} =
        Ecto.Migrator.with_repo(repo, fn repo ->
          Ecto.Migrator.run(repo, :up, all: true)
          Ooll.Genres.Taxonomy.upsert_all(repo)
        end)
    end

    :ok
  end

  def rollback(repo, version) do
    load_app()
    {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :down, to: version))
  end

  @doc "Promote an existing account to admin (and verified)."
  def make_admin(email) do
    load_app()

    {:ok, res, _} =
      Ecto.Migrator.with_repo(Ooll.Repo, fn _repo -> Ooll.Accounts.promote_admin(email) end)

    case res do
      {:ok, u} -> IO.puts("#{u.email} is now an admin")
      {:error, reason} -> IO.puts("Could not promote #{email}: #{inspect(reason)}")
    end
  end

  @doc """
  Load the optional demo data. Never runs automatically in production.
  Works on a running node (`bin/ooll rpc "Ooll.Release.seed_demo()"`) or
  standalone (`bin/ooll eval ...`), where it boots the app without the web server.
  """
  def seed_demo do
    unless Process.whereis(Ooll.Repo) do
      load_app()
      endpoint = Application.get_env(@app, OollWeb.Endpoint, [])
      Application.put_env(@app, OollWeb.Endpoint, Keyword.put(endpoint, :server, false))
      {:ok, _} = Application.ensure_all_started(@app)
    end

    Code.eval_file(Application.app_dir(@app, "priv/repo/demo_seeds.exs"))
    :ok
  end

  defp repos, do: Application.fetch_env!(@app, :ecto_repos)

  defp load_app do
    Application.ensure_all_started(:ssl)
    Application.ensure_loaded(@app)
  end
end
