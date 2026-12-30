defmodule Ooll.DeveloperValuation.Report do
  @moduledoc """
  A stored valuation report: the short summary for Free users, or the full
  structured Premium report. Also builds the report sections from a valuation
  snapshot so old reports are never rewritten when the methodology changes.
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias Ooll.Repo
  alias Ooll.DeveloperValuation.{Benchmark, MarketData, Valuation}

  schema "valuation_reports" do
    belongs_to :valuation, Ooll.DeveloperValuation.Valuation
    field :report_version, :integer, default: 1
    field :report_kind, :string, default: "summary"
    field :structured_report, :map, default: %{}
    field :share_token_hash, :string
    field :share_expires_at, :utc_datetime
    field :revoked_at, :utc_datetime

    timestamps(type: :utc_datetime)
  end

  def changeset(report, attrs) do
    report
    |> cast(attrs, [
      :valuation_id,
      :report_version,
      :report_kind,
      :structured_report,
      :share_token_hash,
      :share_expires_at,
      :revoked_at
    ])
    |> validate_required([:valuation_id, :report_version, :report_kind])
    |> validate_inclusion(:report_kind, ~w(summary premium))
    |> unique_constraint([:valuation_id, :report_version])
  end

  def share_active?(%__MODULE__{} = report) do
    report.share_token_hash != nil and report.revoked_at == nil and
      (report.share_expires_at == nil or
         DateTime.compare(report.share_expires_at, DateTime.utc_now(:second)) == :gt)
  end

  def share_active?(_), do: false

  def hash_token(token) when is_binary(token) do
    :crypto.hash(:sha256, token) |> Base.encode16(case: :lower)
  end

  @doc """
  Builds report sections for a valuation snapshot. The `plan` is `:premium` or
  `:free`. Free reports store only a short summary and a locked-section preview,
  so detailed Premium sections are never present in the database for free users.
  """
  def build(%Valuation{} = v, plan, history \\ []) do
    s = v.summary || %{}
    bench = benchmark_for(v)

    base = %{
      "tier" => if(plan == :premium, do: "premium", else: "free"),
      "methodology_version" => v.methodology_version,
      "generated_at" => iso(v.generated_at),
      "status" => v.status,
      "selected" => %{
        "role" => v.selected_role,
        "seniority" => v.seniority,
        "region" => v.region,
        "currency" => v.currency,
        "engagement_type" => v.engagement_type,
        "basis" => v.basis
      },
      "evidence_index" => v.evidence_index,
      "confidence" => v.confidence,
      "confidence_reason" => v.confidence_reason,
      "compensation" => compensation(v, bench),
      "suggested" => %{
        "roles" => s["suggested_roles"] || [],
        "seniority" => s["suggested_seniority"],
        "seniority_reason" => s["suggested_seniority_reason"]
      },
      "limitations" => s["limitations"] || []
    }

    case plan do
      :premium ->
        Map.merge(base, %{
          "executive_snapshot" => %{
            "selected" => base["selected"],
            "evidence_index" => v.evidence_index,
            "confidence" => v.confidence,
            "confidence_reason" => v.confidence_reason,
            "compensation" => base["compensation"],
            "benchmark_as_of" => iso(v.benchmark_as_of)
          },
          "portfolio_review" => %{
            "repositories" => s["repositories"] || [],
            "categories" => s["categories"] || %{},
            "missing" => s["missing"] || [],
            "note" =>
              "Repository evidence comes from public metadata stored by Ooll. Private work is not penalised."
          },
          "technical_evidence_map" => %{
            "languages" => s["languages"] || %{},
            "topics" => s["topics"] || %{},
            "repositories" => s["repositories"] || [],
            "note" =>
              "Languages and topics show tools used in public work. They show use, not proficiency."
          },
          "engineering_quality" => %{
            "category" => category(s, "engineering_practice"),
            "missing" => s["missing"] || [],
            "note" =>
              "Release discipline and visible practice topics are scored. Test suites, CI workflows and code review history are not inspected from stored metadata."
          },
          "consistency_analysis" => %{
            "category" => category(s, "consistency"),
            "activity_events" => s["activity_count"] || 0,
            "note" =>
              "Activity is counted over a 12-month window in active months, not lifetime commit volume or streaks."
          },
          "open_source_footprint" => %{
            "category" => category(s, "open_source"),
            "note" =>
              "Maintained releases and repositories forked by others are signals. Stars and forks are not treated as direct quality measures."
          },
          "market_comparison" => market_comparison(v, bench),
          "scenario_analysis" => %{
            "selected" => base["selected"],
            "note" =>
              "Each scenario is a separate dated calculation. Change role, seniority, region, currency or engagement type to compare approved benchmarks where data exists."
          },
          "strengths_gaps" => %{
            "strengths" => s["strengths"] || [],
            "gaps" => s["gaps"] || []
          },
          "improvement_plan" => improvement_plan(s),
          "valuation_history" => history_rows(history),
          "share_controls" => %{
            "default" => "private",
            "note" =>
              "The detailed report is private by default. Only the owner can create or revoke a share link or export."
          }
        })

      _ ->
        Map.merge(base, %{
          "sections" => locked_sections(),
          "preview" => %{
            "repositories" => Enum.take(s["repositories"] || [], 2),
            "categories" => few_categories(s["categories"] || %{}),
            "gaps" => Enum.take(s["gaps"] || [], 2)
          }
        })
    end
  end

  def locked_sections do
    [
      %{"key" => "evidence", "title" => "Technical evidence map", "locked" => true},
      %{"key" => "market", "title" => "Market comparison", "locked" => true},
      %{"key" => "portfolio", "title" => "Portfolio review", "locked" => true},
      %{"key" => "growth", "title" => "90-day growth plan", "locked" => true},
      %{"key" => "history", "title" => "Valuation history and trend", "locked" => true}
    ]
  end

  def compensation(%Valuation{} = v, bench) do
    if bench != nil and is_integer(v.compensation_min) and is_integer(v.compensation_max) do
      %{
        "available" => true,
        "min" => v.compensation_min,
        "max" => v.compensation_max,
        "median" => v.compensation_median,
        "currency" => v.currency,
        "basis" => v.basis,
        "engagement_type" => v.engagement_type,
        "benchmark_as_of" => iso(v.benchmark_as_of),
        "source_name" => bench.source_name,
        "source_url" => bench.source_url,
        "sample_size" => bench.sample_size,
        "quality_status" => bench.quality_status,
        "methodology" => bench.methodology
      }
    else
      %{
        "available" => false,
        "currency" => v.currency,
        "basis" => v.basis,
        "reason" =>
          "No market reference data is available for this region and currency."
      }
    end
  end

  def benchmark_for(%Valuation{} = v) do
    case v.benchmark do
      %Benchmark{} = b ->
        b

      _ ->
        cond do
          not is_nil(v.benchmark_id) ->
            Repo.get(Benchmark, v.benchmark_id)

          is_integer(v.compensation_min) and is_integer(v.compensation_max) ->
            MarketData.resolve(%{
              role: v.selected_role,
              seniority: v.seniority,
              region: v.region,
              currency: v.currency,
              engagement: v.engagement_type,
              basis: v.basis
            })

          true ->
            nil
        end
    end
  end

  def benchmark_for(_), do: nil

  defp market_comparison(_v, nil) do
    %{
      "benchmark" => nil,
      "positioning" => "Not available. There is no market reference data for this cohort.",
      "note" =>
        "Ooll does not invent a compensation range when reference data is missing."
    }
  end

  defp market_comparison(v, %Benchmark{} = b) do
    base_positioning =
      if is_integer(b.sample_size) and b.sample_size >= 30 do
        "A cohort sample of #{b.sample_size} observations is available. The range below is the cohort band, not a personal offer."
      else
        "The cohort sample is small (#{b.sample_size || 0} observations), so Ooll shows the source range and does not claim a precise market position."
      end

    positioning =
      if b.id == nil do
        base_positioning <>
          " This range is derived from Ooll's dated 2025 market reference table for the selected region, role, seniority, engagement type and currency."
      else
        base_positioning
      end

    %{
      "benchmark" => %{
        "derived" => b.id == nil,
        "role_family" => b.role_family,
        "seniority" => b.seniority,
        "geography" => b.geography,
        "currency" => b.currency,
        "engagement_type" => b.engagement_type,
        "basis" => b.basis,
        "min_amount" => b.min_amount,
        "max_amount" => b.max_amount,
        "median_amount" => b.median_amount,
        "source_name" => b.source_name,
        "source_url" => b.source_url,
        "sample_size" => b.sample_size,
        "collected_at" => iso(b.collected_at),
        "methodology" => b.methodology,
        "quality_status" => b.quality_status
      },
      "positioning" => positioning,
      "benchmark_date" => iso(v.benchmark_as_of),
      "note" =>
        "Portfolio evidence and market compensation are separate outputs. A strong portfolio does not fix a salary."
    }
  end

  defp improvement_plan(s) do
    gaps = s["gaps"] || []

    if gaps == [] do
      [
        %{
          "window" => "Days 1-30",
          "actions" => [
            "Keep releases, descriptions and profile sync current. Re-run the estimate when your work changes."
          ]
        }
      ]
    else
      windows = ["Days 1-30", "Days 31-60", "Days 61-90"]

      gaps
      |> Enum.chunk_every(2)
      |> Enum.with_index()
      |> Enum.take(3)
      |> Enum.map(fn {actions, i} ->
        %{"window" => Enum.at(windows, i) || "Next", "actions" => actions}
      end)
    end
  end

  def history_rows(history) do
    Enum.map(history, fn v ->
      %{
        "id" => v.id,
        "generated_at" => iso(v.generated_at),
        "evidence_index" => v.evidence_index,
        "confidence" => v.confidence,
        "status" => v.status,
        "selected_role" => v.selected_role,
        "seniority" => v.seniority,
        "region" => v.region,
        "currency" => v.currency,
        "engagement_type" => v.engagement_type,
        "compensation_min" => v.compensation_min,
        "compensation_max" => v.compensation_max,
        "methodology_version" => v.methodology_version
      }
    end)
  end

  defp category(s, key) do
    get_in(s, ["categories", key]) || %{}
  end

  defp few_categories(categories) do
    categories
    |> Enum.sort_by(fn {_k, c} -> -(c["weight"] || 0.0) end)
    |> Enum.take(3)
    |> Map.new()
  end

  defp iso(nil), do: nil
  defp iso(%DateTime{} = d), do: DateTime.to_iso8601(d)
end
