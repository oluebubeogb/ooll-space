defmodule Ooll.DeveloperValuation.Benchmarks do
  @moduledoc """
  Retrieves only approved, dated market benchmark cohorts and manages them for
  admins. Benchmarks carry source, collection date, sample size, geography and
  methodology. A stale benchmark is never used.
  """
  import Ecto.Query

  alias Ooll.Repo
  alias Ooll.DeveloperValuation.{Benchmark, MarketData}

  # 18 months. Older benchmarks are treated as stale and withheld.
  @max_age_days 548

  def max_age_days, do: @max_age_days

  def list(limit \\ 100) do
    Repo.all(from b in Benchmark, order_by: [desc: b.collected_at, desc: b.id], limit: ^limit)
  end

  def get(id) do
    case Integer.parse(to_string(id)) do
      {n, ""} -> Repo.get(Benchmark, n)
      _ -> nil
    end
  end

  @doc """
  Finds the newest approved, fresh benchmark for a scenario map with atom keys
  `:role`, `:seniority`, `:region`, `:currency`, `:engagement`, `:basis`.
  When the database has no approved, fresh row for the exact cohort, the
  dated real-world reference table derives one from the regional 2025 anchor.
  Returns nil only when the region or currency is outside the reference table.
  """
  def approved_for(scenario) when is_map(scenario) do
    case approved_in_db(scenario) do
      %Benchmark{} = benchmark -> benchmark
      nil -> MarketData.resolve(scenario)
    end
  end

  defp approved_in_db(scenario) do
    q =
      from b in Benchmark,
        where:
          b.quality_status == "approved" and b.role_family == ^scenario.role and
            b.seniority == ^scenario.seniority and b.geography == ^scenario.region and
            b.currency == ^scenario.currency and b.engagement_type == ^scenario.engagement and
            b.basis == ^scenario.basis and not is_nil(b.min_amount) and
            not is_nil(b.max_amount),
        order_by: [desc: b.collected_at, desc: b.id]

    q |> Repo.all() |> Enum.find(&fresh?/1)
  end

  def fresh?(%Benchmark{collected_at: %DateTime{} = at}) do
    cutoff = DateTime.add(DateTime.utc_now(:second), -@max_age_days * 86_400, :second)
    DateTime.compare(at, cutoff) != :lt
  end

  def fresh?(_), do: false

  def create(attrs) when is_map(attrs) do
    %Benchmark{} |> Benchmark.changeset(attrs) |> Repo.insert()
  end

  def set_status(%Benchmark{} = benchmark, status) when status in ~w(approved pending rejected) do
    benchmark |> Ecto.Changeset.change(quality_status: status) |> Repo.update()
  end

  def set_status(_, _), do: {:error, :invalid_status}
end
