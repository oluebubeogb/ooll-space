defmodule Ooll.DeveloperValuation do
  @moduledoc """
  Orchestrates the Developer Valuation engine: opt-in requests, versioned
  calculations, server-side Free/Premium checks, corrections, repository
  exclusions, sharing and history. It reads stored GitHub profile data only
  and never calls GitHub.
  """
  import Ecto.Query

  alias Ooll.Accounts.User
  alias Ooll.Repo
  alias Ooll.GitHub.{Activity, Discovery, Policy, Profile, Repository}

  alias Ooll.DeveloperValuation.{
    Benchmarks,
    Entitlements,
    Evidence,
    Feedback,
    Report,
    Valuation,
    ValuationEvidence
  }

  @methodology_version "1.1"
  @roles [
    {"Software engineer", "software_engineer"},
    {"Frontend engineer", "frontend_engineer"},
    {"Backend engineer", "backend_engineer"},
    {"Mobile engineer", "mobile_engineer"},
    {"Data engineer", "data_engineer"},
    {"Machine learning engineer", "ml_engineer"},
    {"DevOps / platform engineer", "devops_engineer"},
    {"Product designer", "product_designer"},
    {"Other technical role", "other"}
  ]
  @seniorities [
    {"Intern", "intern"},
    {"Junior", "junior"},
    {"Mid-level", "mid"},
    {"Senior", "senior"},
    {"Staff", "staff"},
    {"Lead / principal", "lead"}
  ]
  @regions [
    {"Worldwide / remote", "worldwide"},
    {"Nigeria", "nigeria"},
    {"Kenya", "kenya"},
    {"South Africa", "south_africa"},
    {"Ghana", "ghana"},
    {"Egypt", "egypt"},
    {"United Kingdom", "united_kingdom"},
    {"Germany", "germany"},
    {"France", "france"},
    {"United States", "united_states"},
    {"Canada", "canada"},
    {"India", "india"},
    {"Singapore", "singapore"},
    {"United Arab Emirates", "uae"},
    {"Brazil", "brazil"},
    {"Australia", "australia"}
  ]
  @currencies [
    {"NGN", "NGN"},
    {"USD", "USD"},
    {"EUR", "EUR"},
    {"GBP", "GBP"},
    {"KES", "KES"},
    {"ZAR", "ZAR"},
    {"GHS", "GHS"},
    {"EGP", "EGP"},
    {"INR", "INR"},
    {"CAD", "CAD"},
    {"AUD", "AUD"},
    {"AED", "AED"},
    {"BRL", "BRL"}
  ]
  @engagements [
    {"Employee", "employee"},
    {"Contract", "contract"},
    {"Freelance", "freelance"}
  ]
  @bases [{"Gross", "gross"}, {"Net", "net"}]

  def methodology_version, do: @methodology_version

  def limitations do
    [
      "This is an estimate from public repository evidence and dated market benchmarks. It is not a salary offer, a skill test or a measure of human worth.",
      "Actual offers depend on interviews, responsibilities, experience, location, negotiation and employer budget.",
      "GitHub data cannot show private work, employment performance, collaboration quality or full skill level.",
      "Protected or sensitive personal traits are never used.",
      "The GitHub profile README repository (username/username) and README text are excluded from evidence.",
      "The estimate is advisory and informational. It must not be used to rank, reject or automatically select candidates."
    ]
  end

  def roles, do: @roles
  def seniorities, do: @seniorities
  def regions, do: @regions
  def currencies, do: @currencies
  def engagements, do: @engagements
  def bases, do: @bases

  def options do
    %{
      "roles" => @roles,
      "seniorities" => @seniorities,
      "role_options" => [{"Auto-detect from repositories", "auto"} | @roles],
      "seniority_options" => [{"Auto-detect from repositories", "auto"} | @seniorities],
      "regions" => @regions,
      "currencies" => @currencies,
      "engagements" => @engagements,
      "bases" => @bases
    }
  end

  def label(kind, value) do
    case Enum.find(Map.get(options(), kind, []), fn {_label, v} -> v == value end) do
      {label, _} -> label
      nil -> to_string(value)
    end
  end

  # ---------------------------------------------------------------- reads

  @doc "The claimed, non-suppressed GitHub profile for this Ooll user, with repositories."
  def claimed_profile(%User{} = user) do
    case Discovery.claimed_profile_for_user(user.id) do
      %Profile{suppressed_at: nil} = profile -> Repo.preload(profile, :repositories)
      _ -> nil
    end
  end

  def owner?(%User{id: uid}, %Valuation{ooll_user_id: uid}), do: true
  def owner?(_, _), do: false

  def latest(user, profile \\ nil)

  def latest(%User{} = user, nil) do
    case claimed_profile(user) do
      nil -> nil
      %Profile{} = profile -> latest_for(user, profile)
    end
  end

  def latest(%User{} = user, %Profile{} = profile), do: latest_for(user, profile)

  def latest_for(%User{} = user, %Profile{} = profile) do
    Repo.one(
      from v in Valuation,
        where: v.ooll_user_id == ^user.id and v.github_profile_id == ^profile.id,
        order_by: [desc: v.generated_at, desc: v.id],
        limit: 1,
        preload: [:evidence, :benchmark, :reports]
    )
  end

  def get_valuation(id) do
    case Integer.parse(to_string(id)) do
      {n, ""} -> Repo.get(Valuation, n)
      _ -> nil
    end
  end

  @doc "Dated snapshots for the owner's history, newest first."
  def history_snapshots(%User{} = user) do
    Repo.all(
      from v in Valuation,
        where: v.ooll_user_id == ^user.id,
        order_by: [desc: v.generated_at, desc: v.id],
        limit: 30
    )
  end

  @doc "Premium only. Full list of dated snapshots for the owner."
  def history(%User{} = user, %Valuation{} = valuation) do
    with :ok <- authorize(user, valuation),
         :ok <- require_premium(user) do
      {:ok, history_snapshots(user)}
    end
  end

  # ---------------------------------------------------------------- generate / refresh

  @doc """
  Creates a new valuation snapshot for a claimed developer who explicitly asks
  for it. Reuses the latest snapshot when the inputs hash, benchmark and
  methodology version are unchanged, unless `force: true` is given.
  """
  def generate(%User{} = user, params, opts \\ []) when is_map(params) do
    if not Entitlements.enabled?() do
      {:error, :disabled}
    else
      case claimed_profile(user) do
        nil -> {:error, :no_claimed_profile}
        profile -> do_generate(user, profile, params, opts)
      end
    end
  end

  @doc "Manual refresh with fair-use limits (Free: once a day, Premium: once an hour)."
  def refresh(%User{} = user, params \\ nil) do
    case latest(user) do
      nil ->
        {:error, :no_valuation}

      %Valuation{} = latest ->
        cond do
          not owner?(user, latest) ->
            {:error, :forbidden}

          not latest.refresh_enabled ->
            {:error, :refresh_disabled}

          rate_limited?(user, latest) ->
            {:error, {:rate_limited, refresh_retry_at(user, latest)}}

          true ->
            generate(user, params || params_from(latest), force: true)
        end
    end
  end

  defp do_generate(%User{} = user, %Profile{} = profile, params, opts) do
    latest = latest_for(user, profile)

    excluded =
      Keyword.get(opts, :excluded_repository_ids) ||
        (latest && latest.excluded_repository_ids) || []

    professional =
      professional_from(params, (latest && latest.summary["user_supplied"]) || %{})

    repos =
      Repo.all(
        from r in Repository,
          join: pr in Ooll.GitHub.ProfileRepository,
          on: pr.github_repository_id == r.id,
          where: pr.github_profile_id == ^profile.id
      )

    activities =
      Repo.all(
        from a in Activity,
          where: a.github_profile_id == ^profile.id,
          order_by: [desc: a.source_created_at, desc: a.id],
          limit: 200
      )

    ev = Evidence.extract(profile, repos, activities, excluded, professional)

    with {:ok, scenario} <- build_scenario(params, ev) do
      benchmark = Benchmarks.approved_for(scenario)
      status = if ev.insufficient?, do: "not_enough_data", else: "ready"

      inputs_hash =
        inputs_hash(profile, scenario, ev, professional, benchmark, excluded)

      if latest != nil and latest.inputs_hash == inputs_hash and
           latest.methodology_version == @methodology_version and latest.status == status and
           not Keyword.get(opts, :force, false) do
        {:ok, latest}
      else
        insert_snapshot(
          user,
          profile,
          latest,
          scenario,
          ev,
          benchmark,
          status,
          inputs_hash,
          excluded
        )
      end
    end
  end

  defp insert_snapshot(
         user,
         profile,
         latest,
         scenario,
         ev,
         benchmark,
         status,
         inputs_hash,
         excluded
       ) do
    now = DateTime.utc_now(:second)
    plan = Entitlements.plan(user)
    history = history_snapshots(user)
    professional = ev.professional

    summary = build_summary(ev, benchmark, professional)

    attrs = %{
      ooll_user_id: user.id,
      github_profile_id: profile.id,
      status: status,
      selected_role: scenario.role,
      seniority: scenario.seniority,
      region: scenario.region,
      currency: scenario.currency,
      engagement_type: scenario.engagement,
      basis: scenario.basis,
      evidence_index: if(ev.insufficient?, do: nil, else: ev.index),
      compensation_min: benchmark && benchmark.min_amount,
      compensation_max: benchmark && benchmark.max_amount,
      compensation_median: benchmark && benchmark.median_amount,
      benchmark_id: benchmark && benchmark.id,
      benchmark_as_of: benchmark && benchmark.collected_at,
      confidence: ev.confidence,
      confidence_reason: ev.confidence_reason,
      methodology_version: @methodology_version,
      generated_at: now,
      visibility: (latest && latest.visibility) || "private",
      hidden_at: latest && latest.hidden_at,
      refresh_enabled: if(latest == nil, do: true, else: latest.refresh_enabled),
      excluded_repository_ids: Enum.sort(Enum.uniq(excluded)),
      years_experience: professional["years_experience"],
      role_history: professional["role_history"],
      certifications: professional["certifications"],
      portfolio_notes: professional["portfolio_notes"],
      preferred_work_type: professional["preferred_work_type"],
      inputs_hash: inputs_hash,
      summary: summary
    }

    with {:ok, valuation} <- %Valuation{} |> Valuation.changeset(attrs) |> Repo.insert() do
      insert_evidence(valuation, ev, now)
      structured = Report.build(valuation, plan, [valuation | history])

      {:ok, _report} =
        %Report{}
        |> Report.changeset(%{
          valuation_id: valuation.id,
          report_version: 1,
          report_kind: if(plan == :premium, do: "premium", else: "summary"),
          structured_report: structured
        })
        |> Repo.insert()

      {:ok, Repo.get!(Valuation, valuation.id) |> Repo.preload([:evidence, :benchmark, :reports])}
    end
  end

  defp insert_evidence(_valuation, %{signals: []}, _now), do: :ok

  defp insert_evidence(valuation, ev, now) do
    rows =
      Enum.map(ev.signals, fn s ->
        %{
          valuation_id: valuation.id,
          category: s.category,
          signal_key: s.signal_key,
          normalized_value: s.normalized_value,
          explanation: s.explanation,
          source_type: s.source_type,
          source_url: s.source_url,
          observed_at: s.observed_at,
          confidence: s.confidence,
          evidence_payload: s.evidence_payload,
          inserted_at: now,
          updated_at: now
        }
      end)

    Repo.insert_all(ValuationEvidence, rows)
  end

  @doc """
  Ephemeral, unsaved estimate for a GitHub profile that has no owner valuation
  yet. Used on the public valuation page, including unclaimed profiles.
  """
  def preview(%Profile{} = profile, params \\ %{}) when is_map(params) do
    if not Entitlements.enabled?() do
      {:error, :disabled}
    else
      professional = professional_from(params, %{})

      repos =
        Repo.all(
          from r in Repository,
            join: pr in Ooll.GitHub.ProfileRepository,
            on: pr.github_repository_id == r.id,
            where: pr.github_profile_id == ^profile.id
        )

      activities =
        Repo.all(
          from a in Activity,
            where: a.github_profile_id == ^profile.id,
            order_by: [desc: a.source_created_at, desc: a.id],
            limit: 200
        )

      ev = Evidence.extract(profile, repos, activities, [], professional)

      with {:ok, scenario} <- build_scenario(params, ev) do
        benchmark = Benchmarks.approved_for(scenario)
        status = if ev.insufficient?, do: "not_enough_data", else: "ready"
        now = DateTime.utc_now(:second)

        valuation = %Valuation{
          github_profile_id: profile.id,
          status: status,
          selected_role: scenario.role,
          seniority: scenario.seniority,
          region: scenario.region,
          currency: scenario.currency,
          engagement_type: scenario.engagement,
          basis: scenario.basis,
          evidence_index: if(ev.insufficient?, do: nil, else: ev.index),
          compensation_min: benchmark && benchmark.min_amount,
          compensation_max: benchmark && benchmark.max_amount,
          compensation_median: benchmark && benchmark.median_amount,
          benchmark_id: benchmark && benchmark.id,
          benchmark: benchmark,
          benchmark_as_of: benchmark && benchmark.collected_at,
          confidence: ev.confidence,
          confidence_reason: ev.confidence_reason,
          methodology_version: @methodology_version,
          generated_at: now,
          visibility: "private",
          refresh_enabled: false,
          excluded_repository_ids: [],
          summary: build_summary(ev, benchmark, professional),
          years_experience: professional["years_experience"],
          role_history: professional["role_history"],
          certifications: professional["certifications"],
          portfolio_notes: professional["portfolio_notes"],
          preferred_work_type: professional["preferred_work_type"]
        }

        {:ok, %{valuation: valuation, report: Report.build(valuation, :free), tier: :free}}
      end
    end
  end

  defp build_summary(ev, benchmark, professional) do
    %{
      "suggested_roles" => (ev.roles || %{})["roles"] || [],
      "suggested_seniority" => (ev.roles || %{})["seniority"],
      "suggested_seniority_reason" => (ev.roles || %{})["seniority_reason"],
      "missing" => ev.missing,
      "gaps" => ev.gaps,
      "strengths" => ev.strengths,
      "categories" => ev.categories,
      "languages" => ev.languages,
      "topics" => ev.topics,
      "repositories" => ev.repositories,
      "activity_count" => ev.activity_count,
      "repository_count" => ev.repository_count,
      "benchmark_available" => benchmark != nil,
      "benchmark_derived" => benchmark != nil and benchmark.id == nil,
      "user_supplied" => professional,
      "limitations" => limitations(),
      "evidence_counts" => %{
        "repositories" => ev.repository_count,
        "activity_events" => ev.activity_count
      }
    }
  end

  # ---------------------------------------------------------------- reports and entitlement

  @doc """
  Returns the report the user is allowed to see. Free users get only the short
  summary report; Premium users get the full structured report. A Premium report
  is never returned to a Free user, even after the entitlement expires.
  """
  def report_for(%User{} = user, %Valuation{} = valuation) do
    with :ok <- authorize(user, valuation) do
      plan = Entitlements.plan(user)
      report = Repo.get_by(Report, valuation_id: valuation.id)

      cond do
        plan == :free and report != nil and report.report_kind == "summary" ->
          {:ok, report}

        plan == :free ->
          {:ok,
           %Report{
             valuation_id: valuation.id,
             report_version: 1,
             report_kind: "summary",
             structured_report: Report.build(valuation, :free)
           }}

        report != nil and report.report_kind == "premium" ->
          {:ok, report}

        true ->
          upgrade_report(user, valuation, report)
      end
    end
  end

  defp upgrade_report(user, valuation, report) do
    valuation = Repo.preload(valuation, :benchmark)
    structured = Report.build(valuation, :premium, history_snapshots(user))

    result =
      if report do
        report
        |> Ecto.Changeset.change(report_kind: "premium", structured_report: structured)
        |> Repo.update()
      else
        %Report{}
        |> Report.changeset(%{
          valuation_id: valuation.id,
          report_version: 1,
          report_kind: "premium",
          structured_report: structured
        })
        |> Repo.insert()
      end

    case result do
      {:ok, updated} -> {:ok, updated}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "Premium scenario comparison: other seniority/engagement cohorts with the same role, region and currency."
  def scenarios(%User{} = user, %Valuation{} = valuation) do
    cond do
      not owner?(user, valuation) ->
        {:error, :forbidden}

      not Entitlements.premium?(user) ->
        {:error, :premium_required}

      true ->
        base = scenario_map(valuation)

        rows =
          for {seniority_label, seniority} <- @seniorities,
              {engagement_label, engagement} <- @engagements,
              seniority != valuation.seniority or engagement != valuation.engagement_type do
            sc = %{base | seniority: seniority, engagement: engagement}

            case Benchmarks.approved_for(sc) do
              nil ->
                %{
                  "label" => "#{seniority_label} · #{engagement_label}",
                  "seniority" => seniority,
                  "engagement_type" => engagement,
                  "available" => false
                }

              b ->
                %{
                  "label" => "#{seniority_label} · #{engagement_label}",
                  "seniority" => seniority,
                  "engagement_type" => engagement,
                  "available" => true,
                  "min" => b.min_amount,
                  "max" => b.max_amount,
                  "median" => b.median_amount,
                  "benchmark_as_of" => iso(b.collected_at),
                  "source_name" => b.source_name
                }
            end
          end

        {:ok, rows}
    end
  end

  # ---------------------------------------------------------------- owner controls

  def update_controls(%User{} = user, attrs) when is_map(attrs) do
    case latest(user) do
      nil ->
        {:error, :no_valuation}

      %Valuation{} = v ->
        if owner?(user, v) do
          {changes, invalid?} =
            Enum.reduce(attrs, {[], false}, fn {key, value}, {acc, err} ->
              case {key, value} do
                {"visibility", val} when val in ["private", "public_summary"] ->
                  {[{:visibility, val} | acc], err}

                {"hidden", val} when is_boolean(val) ->
                  hidden = if(val, do: DateTime.utc_now(:second), else: nil)
                  {[{:hidden_at, hidden} | acc], err}

                {"refresh_enabled", val} when is_boolean(val) ->
                  {[{:refresh_enabled, val} | acc], err}

                _ ->
                  {acc, true}
              end
            end)

          if invalid? do
            {:error, :invalid}
          else
            v |> Ecto.Changeset.change(changes) |> Repo.update()
          end
        else
          {:error, :forbidden}
        end
    end
  end

  @doc "Owner excludes or restores one repository from the evidence. Recalculates without a refresh limit."
  def exclude_repository(%User{} = user, repo_id, excluded?) when is_boolean(excluded?) do
    repo_id = to_int(repo_id)

    case latest(user) do
      nil ->
        {:error, :no_valuation}

      %Valuation{} = v ->
        if owner?(user, v) do
          ids =
            (v.excluded_repository_ids || [])
            |> List.delete(repo_id)
            |> then(fn list -> if excluded?, do: [repo_id | list], else: list end)
            |> Enum.uniq()
            |> Enum.sort()

          generate(user, params_from(v), force: true, excluded_repository_ids: ids)
        else
          {:error, :forbidden}
        end
    end
  end

  def delete_history(%User{} = user) do
    ids = Repo.all(from v in Valuation, where: v.ooll_user_id == ^user.id, select: v.id)
    Repo.delete_all(from r in Report, where: r.valuation_id in ^ids)
    Repo.delete_all(from f in Feedback, where: f.valuation_id in ^ids)
    Repo.delete_all(from e in ValuationEvidence, where: e.valuation_id in ^ids)
    Repo.delete_all(from v in Valuation, where: v.id in ^ids)
    :ok
  end

  def submit_feedback(%User{} = user, %Valuation{} = valuation, attrs) when is_map(attrs) do
    with :ok <- authorize(user, valuation) do
      type = if attrs["feedback_type"] in Feedback.types(), do: attrs["feedback_type"], else: "correction"
      message = Policy.sanitize(to_string(attrs["message"] || ""), 2000)

      if message == "" do
        {:error, :empty}
      else
        %Feedback{}
        |> Feedback.changeset(%{
          valuation_id: valuation.id,
          user_id: user.id,
          feedback_type: type,
          correction_payload: %{"message" => message},
          status: "open",
          audit: %{
            "methodology_version" => valuation.methodology_version,
            "submitted_at" => DateTime.to_iso8601(DateTime.utc_now(:second))
          }
        })
        |> Repo.insert()
      end
    end
  end

  # ---------------------------------------------------------------- sharing

  @doc "Premium only. Creates a revocable, expiring share link and returns the raw token once."
  def create_share(%User{} = user, %Valuation{} = valuation) do
    with :ok <- authorize(user, valuation),
         :ok <- require_premium(user),
         {:ok, %Report{report_kind: "premium"} = report} <- report_for(user, valuation) do
      token = :crypto.strong_rand_bytes(24) |> Base.url_encode64(padding: false)
      expires = DateTime.add(DateTime.utc_now(:second), 30 * 86_400, :second)

      case report
           |> Ecto.Changeset.change(
             share_token_hash: Report.hash_token(token),
             share_expires_at: expires,
             revoked_at: nil
           )
           |> Repo.update() do
        {:ok, updated} -> {:ok, token, updated}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  def revoke_share(%User{} = user, %Valuation{} = valuation) do
    with :ok <- authorize(user, valuation) do
      case Repo.get_by(Report, valuation_id: valuation.id) do
        nil ->
          {:error, :not_found}

        report ->
          report
          |> Ecto.Changeset.change(
            share_token_hash: nil,
            share_expires_at: nil,
            revoked_at: DateTime.utc_now(:second)
          )
          |> Repo.update()
      end
    end
  end

  @doc """
  Public lookup by raw share token. Valid only while the link is not revoked or
  expired, the report is a Premium report, the valuation is not hidden and the
  owner still has Premium.
  """
  def shared_report(token) when is_binary(token) and byte_size(token) > 0 do
    hash = Report.hash_token(token)
    now = DateTime.utc_now(:second)

    report =
      Repo.one(
        from r in Report,
          join: v in assoc(r, :valuation),
          where:
            r.share_token_hash == ^hash and is_nil(r.revoked_at) and
              r.report_kind == "premium" and
              (is_nil(r.share_expires_at) or r.share_expires_at > ^now) and
              is_nil(v.hidden_at),
          preload: [valuation: :benchmark]
      )

    case report do
      nil ->
        {:error, :not_found}

      %Report{valuation: %Valuation{} = valuation} = report ->
        owner = Repo.get(User, valuation.ooll_user_id)

        if owner != nil and Entitlements.premium?(owner) do
          {:ok, %{report: report, valuation: valuation, owner: owner}}
        else
          {:error, :not_found}
        end
    end
  end

  def shared_report(_), do: {:error, :not_found}

  @doc "Public-safe summary for a public profile. nil unless the owner enabled it."
  def public_summary(user_id) when is_integer(user_id) do
    v =
      Repo.one(
        from v in Valuation,
          where:
            v.ooll_user_id == ^user_id and v.visibility == "public_summary" and
              is_nil(v.hidden_at) and v.status == "ready",
          order_by: [desc: v.generated_at, desc: v.id],
          limit: 1
      )

    case v do
      nil ->
        nil

      %Valuation{} = v ->
        bench = Report.benchmark_for(v)

        %{
          "evidence_index" => v.evidence_index,
          "confidence" => v.confidence,
          "selected" => %{
            "role" => v.selected_role,
            "seniority" => v.seniority,
            "region" => v.region,
            "currency" => v.currency,
            "engagement_type" => v.engagement_type,
            "basis" => v.basis
          },
          "compensation" => Report.compensation(v, bench),
          "generated_at" => v.generated_at,
          "benchmark_as_of" => v.benchmark_as_of,
          "methodology_version" => v.methodology_version
        }
    end
  end

  def public_summary(_), do: nil

  # ---------------------------------------------------------------- internals

  defp authorize(%User{} = user, %Valuation{} = valuation) do
    if owner?(user, valuation), do: :ok, else: {:error, :forbidden}
  end

  defp require_premium(%User{} = user) do
    if Entitlements.premium?(user), do: :ok, else: {:error, :premium_required}
  end

  defp rate_limited?(user, valuation) do
    DateTime.compare(DateTime.utc_now(:second), refresh_retry_at(user, valuation)) == :lt
  end

  defp refresh_retry_at(user, valuation) do
    DateTime.add(
      valuation.generated_at,
      Entitlements.refresh_interval_hours(user) * 3600,
      :second
    )
  end

  defp inputs_hash(profile, scenario, ev, professional, benchmark, excluded) do
    payload = %{
      "methodology_version" => @methodology_version,
      "scenario" => Map.new(scenario, fn {k, v} -> {to_string(k), v} end),
      "profile_synced_at" => iso(profile.last_synced_at),
      "evidence_index" => ev.index,
      "signals" => Enum.map(ev.signals, fn s -> [s.category, s.signal_key, s.normalized_value] end),
      "professional" => professional,
      "benchmark" =>
        benchmark &&
          %{
            "id" => benchmark.id,
            "source" => benchmark.source_name,
            "collected_at" => iso(benchmark.collected_at),
            "min" => benchmark.min_amount,
            "max" => benchmark.max_amount
          },
      "excluded_repository_ids" => Enum.sort(excluded)
    }

    :crypto.hash(:sha256, Jason.encode!(payload)) |> Base.encode16(case: :lower)
  end

  defp scenario_map(%Valuation{} = v) do
    %{
      role: v.selected_role,
      seniority: v.seniority,
      region: v.region,
      currency: v.currency,
      engagement: v.engagement_type,
      basis: v.basis
    }
  end

  defp build_scenario(params, ev \\ nil) do
    inference = (ev && ev.roles) || %{}
    suggested_roles = inference["roles"] || []

    suggested_role =
      case suggested_roles do
        [%{"role" => role} | _] -> role
        _ -> "software_engineer"
      end

    suggested_seniority = inference["seniority"] || "mid"

    with {:ok, role} <- pick_role(get(params, :role), suggested_role),
         {:ok, seniority} <- pick_seniority(get(params, :seniority), suggested_seniority),
         {:ok, region} <- pick(get(params, :region), values(@regions), "worldwide"),
         {:ok, currency} <- pick(get(params, :currency), values(@currencies), "USD"),
         {:ok, engagement} <-
           pick(get(params, :engagement_type), values(@engagements), "employee"),
         {:ok, basis} <- pick(get(params, :basis), values(@bases), "gross") do
      {:ok,
       %{
         role: role,
         seniority: seniority,
         region: region,
         currency: currency,
         engagement: engagement,
         basis: basis
       }}
    end
  end

  defp values(options), do: Enum.map(options, fn {_label, value} -> value end)

  defp normalize(nil), do: nil
  defp normalize(value), do: value |> to_string() |> String.trim()

  defp pick_role(value, suggested) do
    case normalize(value) do
      v when v in [nil, "", "auto"] ->
        {:ok, suggested || "software_engineer"}

      v ->
        if v in values(@roles), do: {:ok, v}, else: {:error, :invalid_scenario}
    end
  end

  defp pick_seniority(value, suggested) do
    case normalize(value) do
      v when v in [nil, "", "auto"] ->
        {:ok, suggested || "mid"}

      v ->
        if v in values(@seniorities), do: {:ok, v}, else: {:error, :invalid_scenario}
    end
  end

  defp pick(nil, _allowed, default), do: {:ok, default}
  defp pick("", _allowed, default), do: {:ok, default}

  defp pick(value, allowed, default) do
    value = value |> to_string() |> String.trim()

    cond do
      value == "" -> {:ok, default}
      value in allowed -> {:ok, value}
      true -> {:error, :invalid_scenario}
    end
  end

  defp get(params, key) when is_map(params) do
    case Map.get(params, key) do
      nil -> Map.get(params, Atom.to_string(key))
      value -> value
    end
  end

  defp professional_from(params, previous) do
    previous = if is_map(previous), do: previous, else: %{}

    %{
      "years_experience" => years(get(params, :years_experience), previous["years_experience"]),
      "role_history" => text(get(params, :role_history), previous["role_history"], 1000),
      "certifications" => text(get(params, :certifications), previous["certifications"], 600),
      "portfolio_notes" => text(get(params, :portfolio_notes), previous["portfolio_notes"], 1000),
      "preferred_work_type" =>
        text(get(params, :preferred_work_type), previous["preferred_work_type"], 60)
    }
  end

  defp years(nil, previous), do: previous

  defp years(value, _previous) do
    case Integer.parse(to_string(value)) do
      {n, _} when n >= 0 and n <= 60 -> n
      _ -> nil
    end
  end

  defp text(nil, previous, _max), do: previous

  defp text(value, _previous, max) do
    case Policy.sanitize(to_string(value), max) do
      "" -> nil
      text -> text
    end
  end

  defp params_from(%Valuation{} = v) do
    us = (v.summary || %{})["user_supplied"] || %{}

    %{
      "role" => v.selected_role,
      "seniority" => v.seniority,
      "region" => v.region,
      "currency" => v.currency,
      "engagement_type" => v.engagement_type,
      "basis" => v.basis,
      "years_experience" => us["years_experience"] || "",
      "role_history" => us["role_history"] || "",
      "certifications" => us["certifications"] || "",
      "portfolio_notes" => us["portfolio_notes"] || "",
      "preferred_work_type" => us["preferred_work_type"] || ""
    }
  end

  defp to_int(v) when is_integer(v), do: v

  defp to_int(v) when is_binary(v) do
    case Integer.parse(v) do
      {n, _} -> n
      _ -> 0
    end
  end

  defp to_int(_), do: 0

  defp iso(nil), do: nil
  defp iso(%DateTime{} = d), do: DateTime.to_iso8601(d)
end
