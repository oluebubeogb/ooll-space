defmodule Ooll.RateLimit do
  @moduledoc """
  ETS-backed rate limiting (per node). Buckets:

    * `:auth`     - sign in / sign up / password reset per IP
    * `:post`     - inputs, comments, messages per user
    * `:react`    - likes/dislikes per user
    * `:upload`   - uploads per user
    * `:valuation` - public developer valuation estimates per username
  """
  use Hammer, backend: :ets

  @rules %{
    auth: {60_000, 10},
    post: {60_000, 20},
    react: {60_000, 120},
    upload: {60_000, 30},
    report: {3_600_000, 20},
    join: {3_600_000, 30},
    meeting: {60_000, 10},
    valuation: {3_600_000, 30}
  }

  @doc "Returns :ok or {:error, :rate_limited}."
  def check(bucket, key) do
    if enabled?() do
      {scale, limit} = Map.fetch!(@rules, bucket)

      case hit("#{bucket}:#{key}", scale, limit) do
        {:allow, _} -> :ok
        {:deny, _} -> {:error, :rate_limited}
      end
    else
      :ok
    end
  end

  defp enabled?, do: Application.get_env(:ooll, :rate_limit, enabled: true)[:enabled] != false
end
