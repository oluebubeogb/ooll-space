defmodule Ooll.Workers.ValuationEvaluate do
  @moduledoc """
  Oban worker for one valuation run. The multi-stage pipeline (live GitHub
  ingestion, ownership analysis, source-file signals, competency scoring,
  seniority, salary range and report generation) runs in a background job.
  The LiveView polls the job state and then loads the finished snapshot.
  """
  use Oban.Worker, queue: :github, max_attempts: 1

  alias Ooll.Accounts
  alias Ooll.DeveloperValuation

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"user_id" => user_id} = args}) do
    params = args["params"] || %{}

    case Accounts.get_user(user_id) do
      nil ->
        {:cancel, "user not found"}

      user ->
        case DeveloperValuation.generate(user, params) do
          {:ok, _valuation} -> :ok
          {:error, reason} -> {:cancel, to_string(inspect(reason))}
        end
    end
  end

  def perform(_job), do: {:cancel, "missing args"}
end
