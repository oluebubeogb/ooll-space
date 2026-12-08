defmodule OollWeb.Plugs.ProxyHeaders do
  @moduledoc """
  Behind Coolify's Traefik: trust X-Forwarded-Proto/Host/Port and take the
  client IP from X-Real-Ip (or the last X-Forwarded-For hop, which Traefik
  appends). Enabled when TRUST_PROXY is true (default in prod).
  """
  @behaviour Plug
  import Plug.Conn

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    if Application.get_env(:ooll, :trust_proxy, false) do
      conn
      |> Plug.RewriteOn.call(
        Plug.RewriteOn.init([:x_forwarded_proto, :x_forwarded_host, :x_forwarded_port])
      )
      |> put_client_ip()
    else
      conn
    end
  end

  defp put_client_ip(conn) do
    ip =
      case get_req_header(conn, "x-real-ip") do
        [ip | _] -> ip
        [] -> conn |> get_req_header("x-forwarded-for") |> List.first() |> last_hop()
      end

    case ip && :inet.parse_address(String.to_charlist(String.trim(ip))) do
      {:ok, addr} -> %{conn | remote_ip: addr}
      _ -> conn
    end
  end

  defp last_hop(nil), do: nil
  defp last_hop(value), do: value |> String.split(",") |> List.last()
end
