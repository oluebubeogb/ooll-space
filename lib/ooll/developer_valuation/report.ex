defmodule Ooll.DeveloperValuation.Report do
  @moduledoc """
  A stored valuation report: the short summary for Free users, or the full
  structured Premium report. Also builds the report sections from a valuation
  snapshot so old reports are never rewritten when the methodology changes.

  The full report follows the standard order: developer overview, portfolio and
  ownership analysis, technical competency scores, strengths, gaps and risks,
  seniority classification, single estimated salary range, hiring
  recommendation with interview questions, and methodology notes.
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
    field :accepted_at, :utc_datetime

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
      :revoked_at,
      :accepted_at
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

  def section_order do
    [
      "Developer overview",
      "GitHub portfolio & ownership analysis",
      "Technical competency scores",
      "Technical strengths",
      "Gaps / risks",
      "Seniority classification",
      "Estimated market salary",
      "Hiring recommendation & interview questions",
      "Evidence confidence & methodology notes"
    ]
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
          "section_order" => section_order(),
          "developer_overview" => developer_overview(v, s),
          "portfolio_ownership" => s["ownership"] || empty_ownership(),
          "competency_scores" => %{
            "technical_score" => s["technical_score"],
            "competencies" => s["competencies"] || [],
            "weights_note" => ""
          },
          "technical_strengths" => s["strengths"] || [],
          "gaps_risks" => s["gaps"] || [],
          "seniority_assessment" => s["seniority_assessment"] || empty_seniority(),
          "estimated_salary" => estimated_salary(v, bench, s),
          "hiring_recommendation" => s["hiring"] || empty_hiring(),
          "evidence_methodology" => evidence_methodology(v, s, bench),
          "salary_expectation" => s["salary_expectation"],
          "live_data" => s["live"] || %{"live" => false},
          "portfolio_review" => %{
            "repositories" => s["repositories"] || [],
            "categories" => s["categories"] || %{},
            "missing" => s["missing"] || [],
            "note" =>
              "Repository evidence comes from public GitHub data stored by Ooll plus a live public fetch when available. Private work is not penalised."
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
              "Release discipline, visible practice topics and, when live data is available, file names for tests, CI and deployment are used."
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
              "Maintained releases, merged pull requests to other projects and repositories forked by others are signals. Stars and forks are not treated as direct quality measures."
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
      %{"key" => "overview", "title" => "Developer overview", "locked" => true},
      %{"key" => "ownership", "title" => "Portfolio and ownership analysis", "locked" => true},
      %{"key" => "competencies", "title" => "Technical competency scores", "locked" => true},
      %{"key" => "hiring", "title" => "Hiring recommendation and interview questions", "locked" => true},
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

  # ---------------------------------------------------------------- sections

  defp developer_overview(%Valuation{} = v, s) do
    p = s["profile"] || %{}
    ownership = s["ownership"] || %{}
    live = s["live"] || %{}

    %{
      "login" => p["login"],
      "name" => p["name"],
      "profile_url" => p["url"],
      "bio" => p["bio"],
      "location" => p["location"],
      "role" => v.selected_role,
      "seniority" => v.seniority,
      "technical_score" => s["technical_score"],
      "original_work_percent" => ownership["original_work_percent"],
      "public_repositories" => s["repository_count"] || 0,
      "live" => live["live"] == true,
      "fetched_at" => live["fetched_at"],
      "summary" =>
        "#{p["name"] || p["login"] || "Developer"} is assessed as a #{Ooll.DeveloperValuation.label("roles", v.selected_role)} for the selected #{Ooll.DeveloperValuation.label("regions", v.region)} market. Overall technical score: #{s["technical_score"] || "not available"}. Original work share: #{ownership["original_work_percent"] || 0}%."
    }
  end

  defp estimated_salary(%Valuation{} = v, bench, s) do
    comp = compensation(v, bench)
    meta = s["expectation_meta"] || %{}

    drivers =
      [
        if(is_integer(s["technical_score"]),
          do: "Demonstrated technical ability: overall score #{s["technical_score"]}/100.",
          else: nil
        ),
        "Seniority classification: #{get_in(s, ["seniority_assessment", "classification"]) || v.seniority}.",
        "Selected market cohort: #{Ooll.DeveloperValuation.label("roles", v.selected_role)}, #{Ooll.DeveloperValuation.label("regions", v.region)}, #{v.currency}, #{v.engagement_type}, #{v.basis}.",
        if(bench != nil,
          do: "Dated benchmark: #{bench.source_name} (collected #{date_text(iso(bench.collected_at))}, sample #{bench.sample_size || 0}).",
          else: nil
        ),
        if(meta["applied"] == true,
          do: "Self-reported salary expectation shifted the range by #{meta["shift"]} #{v.currency} (limited to 10% of the benchmark band). It never replaces the benchmark.",
          else: nil
        )
      ]
      |> Enum.reject(&is_nil/1)

    %{
      "available" => comp["available"],
      "min" => v.compensation_min,
      "max" => v.compensation_max,
      "median" => v.compensation_median,
      "currency" => v.currency,
      "period" => "monthly",
      "basis" => v.basis,
      "heading" => "Estimated monthly salary",
      "range_text" =>
        if(comp["available"],
          do: "#{v.currency} #{short_money(v.compensation_min)} - #{v.currency} #{short_money(v.compensation_max)}",
          else: "Not available"
        ),
      "context_line" =>
        "#{String.capitalize(v.basis)} per month · #{Ooll.DeveloperValuation.label("regions", v.region)}",
      "drivers" => drivers,
      "expectation_impact" => %{
        "applied" => meta["applied"] == true,
        "self_reported" => meta["self_reported"] == true,
        "note" =>
          "A self-reported salary expectation can move the bounds by at most 10% of the benchmark band. It never replaces the evidence-based range."
      }
    }
  end

  defp evidence_methodology(%Valuation{} = v, s, bench) do
    live = s["live"] || %{}

    %{
      "confidence" => v.confidence,
      "confidence_reason" => v.confidence_reason,
      "methodology_version" => v.methodology_version,
      "generated_at" => iso(v.generated_at),
      "live" => live,
      "benchmark_source" =>
        if(bench != nil,
          do: "#{bench.source_name} (collected #{date_text(iso(bench.collected_at))}).",
          else: "No market reference data was available."
        ),
      "guardrails" => [
        "Forks get credit only for verified changes. The profile README is excluded.",
        "Confidence is shown for every score. Missing evidence is marked \"Insufficient public evidence\".",
        "Commit counts are never used as a productivity metric.",
        "User-supplied claims are labelled and kept separate from verified public data.",
        "Salary benchmarking uses dated market data with a visible source."
      ],
      "notes" => [
        live["note"] || "Live data status is unknown for this snapshot.",
        "Raw public evidence is stored separately from the generated report so the report can be regenerated when the method improves.",
        "Findings are advisory. Do not use this report to rank, reject or automatically select candidates."
      ]
    }
  end

  defp empty_ownership do
    %{
      "original_count" => 0,
      "fork_count" => 0,
      "docs_only_count" => 0,
      "fork_delta_count" => 0,
      "merged_pr_count" => 0,
      "own_ratio" => 0.0,
      "original_work_percent" => 0,
      "contributions" => [],
      "summary" => "No ownership analysis is stored for this snapshot."
    }
  end

  defp empty_seniority do
    %{
      "classification" => "Not available",
      "key" => nil,
      "justification" => "Seniority assessment is not stored for this snapshot.",
      "factors" => []
    }
  end

  defp empty_hiring do
    %{
      "recommendation" => "Not available",
      "summary" => "Hiring signal is not stored for this snapshot. Recalculate the valuation to build it.",
      "next_step" => "",
      "interview_questions" => [],
      "note" => "Decision support only. Do not use this report to auto-reject candidates."
    }
  end

  # ---------------------------------------------------------------- market and growth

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
    rows =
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

    rows
    |> Enum.with_index()
    |> Enum.map(fn {row, i} ->
      Map.put(row, "changes", change_text(row, Enum.at(rows, i + 1)))
    end)
  end

  defp change_text(_row, nil), do: "First recorded snapshot."

  defp change_text(row, older) do
    parts =
      [
        if(is_integer(row["evidence_index"]) and is_integer(older["evidence_index"]) and
             row["evidence_index"] != older["evidence_index"],
           do:
             "Evidence profile changed from #{older["evidence_index"]} to #{row["evidence_index"]}.",
           else: nil
         ),
        if(row["confidence"] != older["confidence"],
          do: "Confidence changed from #{older["confidence"]} to #{row["confidence"]}.",
          else: nil
        ),
        if(row["status"] != older["status"],
          do: "Status changed from #{older["status"]} to #{row["status"]}.",
          else: nil
        ),
        salary_change(row, older),
        if(row["methodology_version"] != older["methodology_version"],
          do:
            "Methodology version changed from v#{older["methodology_version"]} to v#{row["methodology_version"]}. Earlier reports were kept as they were.",
          else: nil
        ),
        if({row["selected_role"], row["seniority"], row["region"], row["currency"],
            row["engagement_type"]} !=
             {older["selected_role"], older["seniority"], older["region"], older["currency"],
              older["engagement_type"]},
           do: "Scenario changed: role, seniority, region, currency or engagement type.",
           else: nil
         )
      ]
      |> Enum.reject(&is_nil/1)

    case parts do
      [] -> "No material change from the previous snapshot."
      _ -> Enum.join(parts, " ")
    end
  end

  defp salary_change(row, older) do
    if is_integer(row["compensation_min"]) and is_integer(row["compensation_max"]) and
         is_integer(older["compensation_min"]) and is_integer(older["compensation_max"]) and
         {row["compensation_min"], row["compensation_max"], row["currency"]} !=
           {older["compensation_min"], older["compensation_max"], older["currency"]} do
      "Estimated range changed from #{older["currency"]} #{group(older["compensation_min"])}-#{group(older["compensation_max"])} to #{row["currency"]} #{group(row["compensation_min"])}-#{group(row["compensation_max"])}."
    else
      nil
    end
  end

  # ---------------------------------------------------------------- helpers

  defp date_text(nil), do: "unknown date"

  defp date_text(iso) when is_binary(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, dt, _} -> Calendar.strftime(dt, "%d %b %Y")
      _ -> iso
    end
  end

  defp group(n) when is_integer(n) do
    n
    |> Integer.to_string()
    |> String.reverse()
    |> String.replace(~r/(\d{3})(?=\d)/, "\\1,")
    |> String.reverse()
  end

  defp group(nil), do: "0"

  defp short_money(n) when is_integer(n) and n >= 1_000_000 do
    m = n / 1_000_000

    if m == Float.round(m), do: "#{trunc(m)}m", else: "#{Float.round(m, 1)}m"
  end

  defp short_money(n) when is_integer(n) and n >= 1_000 do
    k = n / 1_000

    if k == Float.round(k), do: "#{trunc(k)}k", else: "#{Float.round(k, 1)}k"
  end

  defp short_money(n), do: to_string(n)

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
