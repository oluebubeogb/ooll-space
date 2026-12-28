defmodule Ooll.Workers.GitHubImport do
  @moduledoc "Imports a GitHub profile or repository URL from admin discovery."
  use Oban.Worker,
    queue: :github,
    max_attempts: 3,
    unique: [period: 300, fields: [:args, :worker]]

  def enqueue(url), do: %{url: url} |> new() |> Oban.insert()

  @impl true
  def perform(%Oban.Job{args: %{"url" => url}}) do
    case Ooll.GitHub.Discovery.import_url(url) do
      {:ok, _profile} ->
        :ok

      {:error, reason}
      when reason in [
             :not_found,
             :suppressed,
             :empty,
             :invalid_input,
             :invalid_url,
             :unsupported_host,
             :unsupported_url,
             :disabled,
             :invalid_payload
           ] ->
        :discard

      {:error, reason} ->
        {:error, reason}
    end
  end
end

defmodule Ooll.Workers.GitHubProfileSync do
  @moduledoc "Refreshes public metadata and repositories for one imported profile."
  use Oban.Worker,
    queue: :github,
    max_attempts: 3,
    unique: [period: 3600, fields: [:args, :worker]]

  def enqueue(profile_id), do: %{profile_id: profile_id} |> new() |> Oban.insert()

  @impl true
  def perform(%Oban.Job{args: %{"profile_id" => id}}) do
    case Ooll.GitHub.Discovery.sync_profile(id) do
      {:ok, _profile} -> :ok
      {:error, reason} when reason in [:not_found, :disabled, :suppressed] -> :discard
      {:error, reason} -> {:error, reason}
    end
  end
end
