defmodule OollWeb.HealthController do
  @moduledoc "Liveness + database readiness for Coolify / Docker health checks."
  use OollWeb, :controller

  def show(conn, _params) do
    db =
      try do
        Ecto.Adapters.SQL.query!(Ooll.Repo, "SELECT 1", [], timeout: 2_000)
        "ok"
      rescue
        _ -> "error"
      end

    status = if db == "ok", do: 200, else: 503

    conn
    |> put_resp_header("cache-control", "no-store")
    |> put_status(status)
    |> json(%{
      status: if(status == 200, do: "ok", else: "degraded"),
      db: db,
      version: Application.spec(:ooll, :vsn) |> to_string()
    })
  end
end
