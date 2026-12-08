defmodule OollWeb.Plugs.RateLimit do
  @moduledoc "Per-IP rate limit for sensitive endpoints (sign in, OAuth)."
  import Plug.Conn

  def init(opts), do: Keyword.fetch!(opts, :bucket)

  def call(%Plug.Conn{method: "GET"} = conn, :auth), do: conn

  def call(conn, bucket) do
    ip = conn.remote_ip |> :inet.ntoa() |> to_string()

    case Ooll.RateLimit.check(bucket, ip) do
      :ok ->
        conn

      {:error, :rate_limited} ->
        conn
        |> put_resp_content_type("text/plain")
        |> send_resp(429, "Too many attempts. Please wait a minute and try again.")
        |> halt()
    end
  end
end
