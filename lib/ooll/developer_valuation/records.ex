defmodule Ooll.DeveloperValuation.ValuationRepository do
  @moduledoc "One repository row per valuation snapshot (normalized record)."
  use Ecto.Schema

  schema "valuation_repositories" do
    field :valuation_id, :integer
    field :full_name, :string
    field :url, :string
    field :repo_type, :string, default: "original"
    field :credit, :float, default: 0.0
    field :evidence, :string
    timestamps(type: :utc_datetime, updated_at: false)
  end
end

defmodule Ooll.DeveloperValuation.ValuationContribution do
  @moduledoc "One contribution row per valuation snapshot (original repo, fork delta or merged pull request)."
  use Ecto.Schema

  schema "valuation_contributions" do
    field :valuation_id, :integer
    field :repo, :string
    field :url, :string
    field :contribution_type, :string, default: "original"
    field :credit, :float, default: 0.0
    field :evidence, :string
    timestamps(type: :utc_datetime, updated_at: false)
  end
end

defmodule Ooll.DeveloperValuation.ValuationCompetency do
  @moduledoc "One competency score row per valuation snapshot (normalized record)."
  use Ecto.Schema

  schema "valuation_competencies" do
    field :valuation_id, :integer
    field :competency_key, :string
    field :label, :string
    field :weight, :float, default: 0.0
    field :score, :integer
    field :confidence, :string
    field :evidence, :map, default: %{}
    timestamps(type: :utc_datetime, updated_at: false)
  end
end

defmodule Ooll.DeveloperValuation.ValuationSalaryBenchmark do
  @moduledoc "The dated market benchmark used by one valuation snapshot (normalized record)."
  use Ecto.Schema

  schema "valuation_salary_benchmarks" do
    field :valuation_id, :integer
    field :benchmark_id, :integer
    field :role_family, :string
    field :seniority, :string
    field :geography, :string
    field :currency, :string
    field :engagement_type, :string
    field :basis, :string
    field :min_amount, :integer
    field :max_amount, :integer
    field :median_amount, :integer
    field :source_name, :string
    field :source_url, :string
    field :sample_size, :integer
    field :collected_at, :utc_datetime
    field :quality_status, :string
    timestamps(type: :utc_datetime, updated_at: false)
  end
end

defmodule Ooll.DeveloperValuation.ValuationShare do
  @moduledoc "One share link record for a valuation report. The raw token is never stored."
  use Ecto.Schema

  schema "valuation_shares" do
    field :valuation_id, :integer
    field :report_id, :integer
    field :owner_user_id, :integer
    field :token_hash, :string
    field :expires_at, :utc_datetime
    field :revoked_at, :utc_datetime
    field :accepted_at, :utc_datetime
    field :view_count, :integer, default: 0
    timestamps(type: :utc_datetime)
  end
end

defmodule Ooll.DeveloperValuation.SnapshotStore do
  @moduledoc """
  Stores the normalized records of one valuation snapshot: repositories,
  contributions, competencies and the salary benchmark used. The JSON summary
  on `developer_valuations` stays as a read cache. The structured tables make
  the snapshot queryable.
  """
  import Ecto.Query

  alias Ooll.DeveloperValuation.{
    ValuationCompetency,
    ValuationContribution,
    ValuationRepository,
    ValuationSalaryBenchmark
  }

  alias Ooll.Repo

  def store(valuation_id) do
    case Repo.get(Ooll.DeveloperValuation.Valuation, valuation_id) do
      nil ->
        :ok

      valuation ->
        now = DateTime.utc_now(:second)
        s = valuation.summary || %{}
        ownership = s["ownership"] || %{}

        repos =
          (s["repositories"] || [])
          |> Enum.take(60)
          |> Enum.map(fn r ->
            %{
              valuation_id: valuation.id,
              full_name: to_string(r["full_name"] || r["name"] || "repository"),
              url: r["url"] || r["html_url"],
              repo_type: if(r["fork"] == true, do: "fork", else: "original"),
              credit: 1.0,
              evidence: r["description"],
              inserted_at: now
            }
          end)

        contributions =
          (ownership["contributions"] || [])
          |> Enum.take(60)
          |> Enum.map(fn c ->
            %{
              valuation_id: valuation.id,
              repo: to_string(c["repo"] || "repository"),
              url: c["url"],
              contribution_type: to_string(c["type"] || "original"),
              credit: to_float(c["credit"]),
              evidence: c["evidence"],
              inserted_at: now
            }
          end)

        competencies =
          (s["competencies"] || [])
          |> Enum.map(fn c ->
            %{
              valuation_id: valuation.id,
              competency_key: to_string(c["key"] || "unknown"),
              label: c["label"],
              weight: to_float(c["weight"]),
              score: if(is_integer(c["score"]), do: c["score"], else: nil),
              confidence: c["confidence"],
              evidence: %{"items" => c["evidence"] || [], "note" => c["note"]},
              inserted_at: now
            }
          end)

        Repo.delete_all(from r in ValuationRepository, where: r.valuation_id == ^valuation.id)
        Repo.delete_all(from c in ValuationContribution, where: c.valuation_id == ^valuation.id)
        Repo.delete_all(from c in ValuationCompetency, where: c.valuation_id == ^valuation.id)

        Repo.delete_all(
          from b in ValuationSalaryBenchmark, where: b.valuation_id == ^valuation.id
        )

        if repos != [], do: Repo.insert_all(ValuationRepository, repos)
        if contributions != [], do: Repo.insert_all(ValuationContribution, contributions)
        if competencies != [], do: Repo.insert_all(ValuationCompetency, competencies)

        benchmark_row =
          case Ooll.DeveloperValuation.Report.benchmark_for(valuation) do
            nil ->
              []

            b ->
              [
                %{
                  valuation_id: valuation.id,
                  benchmark_id: b.id,
                  role_family: b.role_family,
                  seniority: b.seniority,
                  geography: b.geography,
                  currency: b.currency,
                  engagement_type: b.engagement_type,
                  basis: b.basis,
                  min_amount: b.min_amount,
                  max_amount: b.max_amount,
                  median_amount: b.median_amount,
                  source_name: b.source_name,
                  source_url: b.source_url,
                  sample_size: b.sample_size,
                  collected_at: b.collected_at,
                  quality_status: b.quality_status,
                  inserted_at: now
                }
              ]
          end

        if benchmark_row != [], do: Repo.insert_all(ValuationSalaryBenchmark, benchmark_row)
        :ok
    end
  end

  def delete_for_valuations(ids) when is_list(ids) do
    Repo.delete_all(from r in ValuationRepository, where: r.valuation_id in ^ids)
    Repo.delete_all(from c in ValuationContribution, where: c.valuation_id in ^ids)
    Repo.delete_all(from c in ValuationCompetency, where: c.valuation_id in ^ids)
    Repo.delete_all(from b in ValuationSalaryBenchmark, where: b.valuation_id in ^ids)
    Repo.delete_all(from s in Ooll.DeveloperValuation.ValuationShare, where: s.valuation_id in ^ids)
    :ok
  end

  defp to_float(v) when is_float(v), do: v
  defp to_float(v) when is_integer(v), do: v * 1.0
  defp to_float(_), do: 0.0
end
