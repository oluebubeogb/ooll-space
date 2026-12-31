defmodule Ooll.LiveKit do
  @moduledoc """
  Server-side LiveKit helpers: config check, room names and access tokens.

  Media traffic goes to the LiveKit server, not to the Phoenix node. Tokens are
  signed with HS256 here and issued only after the caller checks membership.
  """
  @default_ttl 2 * 60 * 60

  def config, do: Application.get_env(:ooll, :livekit, [])

  def url, do: present(config()[:url]) || present(System.get_env("LIVEKIT_URL"))
  def api_key, do: present(config()[:api_key]) || present(System.get_env("LIVEKIT_API_KEY"))
  def api_secret, do: present(config()[:api_secret]) || present(System.get_env("LIVEKIT_API_SECRET"))

  def room_prefix,
    do: present(config()[:room_prefix]) || present(System.get_env("LIVEKIT_ROOM_PREFIX")) || "ooll"

  def turn_url, do: present(config()[:turn_url]) || present(System.get_env("TURN_URL"))

  def turn_username,
    do: present(config()[:turn_username]) || present(System.get_env("TURN_USERNAME"))

  def turn_credential,
    do: present(config()[:turn_credential]) || present(System.get_env("TURN_CREDENTIAL"))

  def configured? do
    url() != nil and api_key() != nil and api_secret() != nil
  end

  @doc "Checks that the LiveKit HTTP endpoint answers. Returns {:ok, url} or {:error, reason}."
  def health do
    if configured?() do
      http_url =
        url()
        |> String.replace_prefix("wss://", "https://")
        |> String.replace_prefix("ws://", "http://")

      try do
        case Req.get(http_url, receive_timeout: 4000, retry: false) do
          {:ok, %{status: status}} when status < 500 -> {:ok, http_url}
          {:ok, %{status: status}} -> {:error, "LiveKit answered with HTTP #{status}"}
          {:error, _} -> {:error, "Could not reach LiveKit at #{http_url}"}
        end
      rescue
        _ -> {:error, "Could not reach LiveKit at #{http_url}"}
      end
    else
      {:error, "LIVEKIT_URL, LIVEKIT_API_KEY and LIVEKIT_API_SECRET are not set"}
    end
  end

  @doc "Server-generated, URL-safe, unique room name."
  def room_name(space_id, suffix) do
    "#{room_prefix()}-#{space_id}-#{suffix}"
    |> String.replace(~r/[^a-zA-Z0-9_-]/, "-")
    |> String.slice(0, 120)
  end

  @doc """
  Creates a LiveKit access token for a user in a meeting.

  Options: `:host` (true adds roomAdmin), `:ttl` in seconds.
  """
  def create_token(user, meeting, opts \\ []) do
    if configured?() do
      now = System.system_time(:second)
      ttl = Keyword.get(opts, :ttl, @default_ttl)
      host = Keyword.get(opts, :host, false)

      grants =
        %{
          "roomJoin" => true,
          "room" => meeting.livekit_room_name,
          "canPublish" => true,
          "canSubscribe" => true,
          "canPublishData" => true
        }
        |> then(fn g -> if host, do: Map.put(g, "roomAdmin", true), else: g end)

      header = %{"alg" => "HS256", "typ" => "JWT"}

      payload = %{
        "iss" => api_key(),
        "sub" => to_string(user.id),
        "identity" => to_string(user.id),
        "name" => user.name || user.username || "Member",
        "metadata" =>
          Jason.encode!(%{
            "username" => user.username,
            "name" => user.name,
            "role" => if(host, do: "host", else: "member")
          }),
        "nbf" => now - 10,
        "exp" => now + ttl,
        "video" => grants
      }

      signing_input = encode_segment(header) <> "." <> encode_segment(payload)

      signature =
        :crypto.mac(:hmac, :sha256, api_secret(), signing_input)
        |> Base.url_encode64(padding: false)

      {:ok, signing_input <> "." <> signature}
    else
      {:error, :not_configured}
    end
  end

  defp encode_segment(map) do
    map |> Jason.encode!() |> Base.url_encode64(padding: false)
  end

  defp present(v) when is_binary(v), do: if(String.trim(v) == "", do: nil, else: String.trim(v))
  defp present(_), do: nil
end
