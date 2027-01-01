defmodule Ooll.DeveloperValuation do
  @moduledoc """
  Orchestrates the Developer Valuation engine: opt-in requests, versioned
  calculations, server-side Free/Premium checks, corrections, repository
  exclusions, sharing and history. It reads stored GitHub profile data only
  and never calls GitHub.
  """
  import Ecto.Query
  require Logger

  alias Ooll.Accounts.User
  alias Ooll.Repo
  alias Ooll.GitHub.{Activity, Discovery, Policy, Profile, Repository}

  alias Ooll.DeveloperValuation.{
    Benchmark,
    Benchmarks,
    Entitlements,
    Evidence,
    Feedback,
    Intel,
    LiveSource,
    Report,
    SalaryExpectation,
    SnapshotStore,
    Valuation,
    ValuationEvidence,
    ValuationShare
  }

  @methodology_version "1.9"
  @roles [
    {"Software engineer", "software_engineer"},
    {"Frontend engineer", "frontend_engineer"},
    {"Backend engineer", "backend_engineer"},
    {"Fullstack engineer", "fullstack_engineer"},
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
    {"Strong Mid", "strong_mid"},
    {"Senior", "senior"},
    {"Staff", "staff"},
    {"Lead / principal", "lead"}
  ]
  @regions [
    {"Nigeria", "nigeria"},
    {"Worldwide / remote", "worldwide"},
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

    stored = stored_repos(profile)
    stored_activity = stored_activities(profile)

    {effective_profile, repos, activities, context} =
      live_or_stored(profile, stored, stored_activity)

    ev = Evidence.extract(effective_profile, repos, activities, excluded, professional)

    intel =
      Intel.analyze(
        profile.login,
        repos,
        activities,
        Map.put(context, "excluded_ids", excluded),
        professional
      )

    expectation = SalaryExpectation.for_user(user.id)

    # The assessed seniority (from Intel) drives the auto seniority pick, so
    # the salary band matches the seniority shown in the report.
    ev = Map.put(ev, :intel, intel)

    with {:ok, scenario} <- build_scenario(params, ev) do
      auto = auto_detection(params)
      benchmark = Benchmarks.approved_for(scenario)
      {adjusted_benchmark, expectation_meta} = adjust_benchmark(benchmark, expectation)
      status = if ev.insufficient?, do: "not_enough_data", else: "ready"

      ev =
        ev
        |> Map.put(:live, intel["live"] || %{"live" => false})
        |> Map.put(:auto_detection, auto)
        |> Map.put(:salary_expectation, expectation_view(expectation))
        |> Map.put(:expectation_meta, expectation_meta)
        |> Map.put(:profile_info, %{
          "login" => profile.login,
          "name" => profile.name,
          "url" => profile.html_url,
          "bio" => profile.bio,
          "location" => profile.location,
          "public_repos" => profile.public_repos
        })

      inputs_hash =
        inputs_hash(profile, scenario, ev, professional, adjusted_benchmark, excluded)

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
          adjusted_benchmark,
          status,
          inputs_hash,
          excluded
        )
      end
    end
  end

  defp stored_repos(profile) do
    Repo.all(
      from r in Repository,
        join: pr in Ooll.GitHub.ProfileRepository,
        on: pr.github_repository_id == r.id,
        where: pr.github_profile_id == ^profile.id
    )
  end

  defp stored_activities(profile) do
    Repo.all(
      from a in Activity,
        where: a.github_profile_id == ^profile.id,
        order_by: [desc: a.source_created_at, desc: a.id],
        limit: 200
    )
  end

  defp offline_context do
    %{
      "live" => false,
      "fetched_at" => nil,
      "prs" => [],
      "source" => %{},
      "fork_commit_counts" => %{},
      "source_repos_inspected" => 0
    }
  end

  defp live_or_stored(%Profile{} = profile, stored, stored_activity) do
    case LiveSource.fetch(profile.login) do
      {:ok, snap} ->
        by_github_id = Map.new(stored, fn r -> {r.github_repo_id, r.id} end)
        repos = Enum.map(snap.repos, fn r -> %{r | id: Map.get(by_github_id, r.github_repo_id)} end)
        effective = %{profile | last_synced_at: DateTime.utc_now(:second)}
        activities = merge_activities(stored_activity, snap.activities)
        {effective, repos, activities, snap.context}

      _ ->
        {profile, stored, stored_activity, offline_context()}
    end
  end

  # Live rows are added to stored rows once. A release that is already stored is
  # not counted a second time.
  defp merge_activities(stored, live) do
    seen =
      stored
      |> Enum.filter(fn a -> a.event_type == "release" end)
      |> Enum.map(fn a -> {a.event_type, a.source_url} end)
      |> MapSet.new()

    {acc, _seen} =
      Enum.reduce(live, {stored, seen}, fn a, {list, seen} ->
        key = {a.event_type, a.source_url}

        if a.event_type == "release" and MapSet.member?(seen, key) do
          {list, seen}
        else
          {[a | list], if(a.event_type == "release", do: MapSet.put(seen, key), else: seen)}
        end
      end)

    acc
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

    result =
      Repo.transaction(fn ->
        case %Valuation{} |> Valuation.changeset(attrs) |> Repo.insert() do
          {:ok, valuation} ->
            insert_evidence(valuation, ev, now)
            store_snapshot(valuation.id)
            structured = Report.build(valuation, plan, [valuation | history])

            case %Report{}
                 |> Report.changeset(%{
                   valuation_id: valuation.id,
                   report_version: 1,
                   report_kind: if(plan == :premium, do: "premium", else: "summary"),
                   structured_report: structured
                 })
                 |> Repo.insert() do
              {:ok, _report} ->
                Repo.get!(Valuation, valuation.id) |> Repo.preload([:evidence, :benchmark, :reports])

              {:error, reason} ->
                Repo.rollback(reason)
            end

          {:error, reason} ->
            Repo.rollback(reason)
        end
      end)

    result
  end

  # The normalized records are an auxiliary index. A failure here must never
  # block a valuation run; the JSON summary on the snapshot stays the source.
  defp store_snapshot(valuation_id) do
    SnapshotStore.store(valuation_id)
  rescue
    error ->
      Logger.error(
        "Valuation snapshot store failed for ##{valuation_id}: " <>
          Exception.format(:error, error, __STACKTRACE__)
      )

      :ok
  catch
    kind, reason ->
      Logger.error("Valuation snapshot store failed for ##{valuation_id}: #{inspect({kind, reason})}")
      :ok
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
          inserted_at: now
        }
      end)

    Repo.insert_all(ValuationEvidence, rows)
  end

  @doc """
  Ephemeral, unsaved estimate for a GitHub profile. Uses a live public fetch
  when GitHub is reachable, otherwise stored repository data. Used on the
  public valuation page, including unclaimed profiles.
  """
  def preview(%Profile{} = profile, params \\ %{}) when is_map(params) do
    if not Entitlements.enabled?() do
      {:error, :disabled}
    else
      with :ok <- check_preview_limit(profile.login || "unknown") do
        {effective, repos, activities, context} = preview_source(profile)

        do_preview(effective, repos, activities, context, params, preview_tier())
      end
    end
  end

  @doc "Ephemeral estimate for any public GitHub username (live fetch first, stored profile fallback)."
  def preview_username(username, params \\ %{}) when is_binary(username) do
    if not Entitlements.enabled?() do
      {:error, :disabled}
    else
      username = normalize_username(username)

      with true <- valid_username?(username) || {:error, :invalid_username},
           :ok <- check_preview_limit(username) do
        case live_subject(username, source_repos: 2) do
          {:ok, profile, repos, activities, context} ->
            do_preview(profile, repos, activities, context, params, preview_tier())

          {:error, reason} ->
            {:error, reason}
        end
      end
    end
  end

  @doc "Full independent evaluation for one username. Used by the comparison feature."
  def evaluate_username(username, params \\ %{}) when is_binary(username) do
    if not Entitlements.enabled?() do
      {:error, :disabled}
    else
      username = normalize_username(username)

      with true <- valid_username?(username) || {:error, :invalid_username},
           :ok <- check_preview_limit(username) do
        case live_subject(username, source_repos: 2) do
          {:ok, profile, repos, activities, context} ->
            case do_preview(profile, repos, activities, context, params, :premium) do
              {:ok, result} -> {:ok, Map.put(result, :username, username)}
              other -> other
            end

          {:error, reason} ->
            {:error, reason}
        end
      end
    end
  end

  # Public estimates fetch live GitHub data. Limit them per username on the server.
  defp check_preview_limit(username) do
    Ooll.RateLimit.check(:valuation, String.downcase(to_string(username)))
  end

  # Everyone gets the full report while the admin switch is off. When the switch
  # is on, a public estimate is the Free summary only.
  defp preview_tier, do: if(Entitlements.paywall_enabled?(), do: :free, else: :premium)

  @doc "Builds an unsaved profile struct from live GitHub data for a username."
  def live_profile(username) when is_binary(username) do
    username = normalize_username(username)

    case LiveSource.profile_only(username) do
      {:ok, profile_map} -> {:ok, profile_struct(profile_map, username)}
      _ -> {:error, :not_found}
    end
  end

  def normalize_username(value) do
    value
    |> to_string()
    |> String.trim()
    |> String.trim_leading("@")
    |> then(fn v -> Regex.replace(~r{\Ahttps?://(www\.)?github\.com/}i, v, "") end)
    |> String.trim_trailing("/")
  end

  def valid_username?(username) when is_binary(username) do
    Regex.match?(~r/^[A-Za-z0-9](?:[A-Za-z0-9-]{0,37}[A-Za-z0-9])?$/, username)
  end

  def valid_username?(_), do: false

  defp preview_source(%Profile{} = profile) do
    stored = if profile.id, do: stored_repos(profile), else: []
    stored_activity = if profile.id, do: stored_activities(profile), else: []
    live_or_stored(profile, stored, stored_activity)
  end

  defp live_subject(username, opts) do
    case LiveSource.fetch(username, opts) do
      {:ok, snap} ->
        profile = live_profile_struct(snap, username)
        {:ok, profile, snap.repos, snap.activities, snap.context}

      _ ->
        case Discovery.get_public_profile(username) do
          %Profile{} = profile ->
            repos = stored_repos(profile)
            activities = stored_activities(profile)

            if repos == [] and activities == [] do
              {:error, :no_profile}
            else
              {:ok, profile, repos, activities, offline_context()}
            end

          _ ->
            {:error, :not_found}
        end
    end
  end

  defp live_profile_struct(snap, username), do: profile_struct(snap.profile, username)

  defp profile_struct(p, username) do
    now = DateTime.utc_now(:second)

    %Profile{
      github_user_id: p["github_user_id"],
      login: p["login"] || username,
      name: p["name"],
      bio: p["bio"],
      avatar_url: p["avatar_url"],
      html_url: p["html_url"] || "https://github.com/#{username}",
      location: p["location"],
      public_repos: p["public_repos"] || 0,
      last_synced_at: now,
      imported_at: now
    }
  end

  defp do_preview(%Profile{} = profile, repos, activities, context, params, tier) do
    professional = professional_from(params, %{})

    ev = Evidence.extract(profile, repos, activities, [], professional)

    intel =
      Intel.analyze(
        profile.login,
        repos,
        activities,
        Map.put(context, "excluded_ids", []),
        professional
      )

    ev =
      ev
      |> Map.put(:intel, intel)
      |> Map.put(:live, intel["live"] || %{"live" => false})
      |> Map.put(:salary_expectation, nil)
      |> Map.put(:expectation_meta, %{"applied" => false})
      |> Map.put(:profile_info, %{
        "login" => profile.login,
        "name" => profile.name,
        "url" => profile.html_url,
        "bio" => profile.bio,
        "location" => profile.location,
        "public_repos" => profile.public_repos
      })

    with {:ok, scenario} <- build_scenario(params, ev) do
      benchmark = Benchmarks.approved_for(scenario)
      status = if ev.insufficient?, do: "not_enough_data", else: "ready"
      now = DateTime.utc_now(:second)

      ev = Map.put(ev, :auto_detection, auto_detection(params))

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

      {:ok, %{valuation: valuation, report: Report.build(valuation, tier), tier: tier}}
    end
  end

  defp build_summary(ev, benchmark, professional) do
    intel = Map.get(ev, :intel) || %{}

    assessed_seniority =
      case get_in(intel, ["seniority_assessment", "key"]) do
        key when key in ["intern", "junior", "mid", "strong_mid", "senior", "staff", "lead"] -> key
        _ -> nil
      end

    base = %{
      "suggested_roles" => (ev.roles || %{})["roles"] || [],
      "suggested_seniority" => assessed_seniority || (ev.roles || %{})["seniority"],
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

    base
    |> Map.merge(intel)
    |> Map.put("profile", Map.get(ev, :profile_info) || %{})
    |> Map.put("salary_expectation", Map.get(ev, :salary_expectation))
    |> Map.put("expectation_meta", Map.get(ev, :expectation_meta) || %{"applied" => false})
    |> Map.put("auto_detection", Map.get(ev, :auto_detection) || %{"role_auto" => true, "seniority_auto" => true})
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
    delete_valuation_ids(ids)
    :ok
  end

  @doc "Owner deletes one valuation snapshot and its reports."
  def delete_snapshot(%User{} = user, snapshot_id) do
    case Repo.get(Valuation, to_int(snapshot_id)) do
      nil ->
        {:error, :not_found}

      %Valuation{} = v ->
        if owner?(user, v) do
          delete_valuation_ids([v.id])
          :ok
        else
          {:error, :forbidden}
        end
    end
  end

  defp delete_valuation_ids(ids) do
    SnapshotStore.delete_for_valuations(ids)
    Repo.delete_all(from r in Report, where: r.valuation_id in ^ids)
    Repo.delete_all(from f in Feedback, where: f.valuation_id in ^ids)
    Repo.delete_all(from e in ValuationEvidence, where: e.valuation_id in ^ids)
    Repo.delete_all(from v in Valuation, where: v.id in ^ids)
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
        {:ok, updated} ->
          now = DateTime.utc_now(:second)

          Repo.update_all(
            from(s in ValuationShare,
              where: s.report_id == ^updated.id and is_nil(s.revoked_at)
            ),
            set: [revoked_at: now, updated_at: now]
          )

          %ValuationShare{}
          |> Ecto.Changeset.change(%{
            valuation_id: valuation.id,
            report_id: updated.id,
            owner_user_id: user.id,
            token_hash: Report.hash_token(token),
            expires_at: expires
          })
          |> Repo.insert()

          {:ok, token, updated}

        {:error, reason} ->
          {:error, reason}
      end
    end
  end

  @doc "Owner confirms that the report describes them correctly. Shared links then say so."
  def accept_report(%User{} = user, %Valuation{} = valuation) do
    with :ok <- authorize(user, valuation) do
      now = DateTime.utc_now(:second)

      case Repo.get_by(Report, valuation_id: valuation.id) do
        nil ->
          {:error, :not_found}

        report ->
          case report |> Ecto.Changeset.change(accepted_at: now) |> Repo.update() do
            {:ok, updated} ->
              Repo.update_all(
                from(s in ValuationShare,
                  where: s.report_id == ^updated.id and is_nil(s.accepted_at)
                ),
                set: [accepted_at: now, updated_at: now]
              )

              {:ok, updated}

            other ->
              other
          end
      end
    end
  end

  def revoke_share(%User{} = user, %Valuation{} = valuation) do
    with :ok <- authorize(user, valuation) do
      case Repo.get_by(Report, valuation_id: valuation.id) do
        nil ->
          {:error, :not_found}

        report ->
          now = DateTime.utc_now(:second)

          result =
            report
            |> Ecto.Changeset.change(
              share_token_hash: nil,
              share_expires_at: nil,
              revoked_at: now
            )
            |> Repo.update()

          case result do
            {:ok, updated} ->
              Repo.update_all(
                from(s in ValuationShare,
                  where: s.report_id == ^updated.id and is_nil(s.revoked_at)
                ),
                set: [revoked_at: now, updated_at: now]
              )

              {:ok, updated}

            other ->
              other
          end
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
          Repo.update_all(
            from(s in ValuationShare, where: s.token_hash == ^hash and is_nil(s.revoked_at)),
            inc: [view_count: 1]
          )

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

  # ---------------------------------------------------------------- salary expectation and queue

  @doc "Current salary expectation for a user, or nil."
  def get_salary_expectation(%User{} = user), do: SalaryExpectation.for_user(user.id)

  @doc "Saves or replaces the claimed developer's salary expectation."
  def save_salary_expectation(%User{} = user, attrs) when is_map(attrs) do
    if claimed_profile(user) == nil do
      {:error, :no_claimed_profile}
    else
      existing = SalaryExpectation.for_user(user.id) || %SalaryExpectation{user_id: user.id}
      attrs = Map.put(attrs, "user_id", user.id)

      existing
      |> SalaryExpectation.changeset(attrs)
      |> Repo.insert_or_update()
      |> case do
        {:ok, expectation} -> {:ok, expectation}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  def delete_salary_expectation(%User{} = user) do
    case SalaryExpectation.for_user(user.id) do
      nil -> {:error, :not_found}
      expectation -> Repo.delete(expectation)
    end
  end

  @doc "Queues one valuation run in Oban and returns the job."
  def enqueue_generate(%User{} = user, params) when is_map(params) do
    args = %{"user_id" => user.id, "params" => stringify_params(params)}

    try do
      Ooll.Workers.ValuationEvaluate.new(args) |> Oban.insert()
    rescue
      _ -> {:error, :queue_unavailable}
    catch
      _, _ -> {:error, :queue_unavailable}
    end
  end

  defp stringify_params(params) do
    Map.new(params, fn {k, v} ->
      value =
        cond do
          is_nil(v) -> ""
          is_binary(v) -> v
          true -> to_string(v)
        end

      {to_string(k), value}
    end)
  end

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
      "intel" => intel_hash(Map.get(ev, :intel) || %{}),
      "salary_expectation" => expectation_hash(Map.get(ev, :salary_expectation)),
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

  defp intel_hash(intel) do
    %{
      "technical_score" => intel["technical_score"],
      "own_ratio" => get_in(intel, ["ownership", "own_ratio"]),
      "classification" => get_in(intel, ["seniority_assessment", "classification"]),
      "competencies" =>
        Enum.map(intel["competencies"] || [], fn c -> [c["key"], c["score"], c["confidence"]] end)
    }
  end

  defp expectation_hash(nil), do: nil

  defp expectation_hash(expectation) when is_map(expectation) do
    %{
      "amount" => expectation["amount"],
      "currency" => expectation["currency"],
      "period" => expectation["period"],
      "employment_type" => expectation["employment_type"],
      "work_arrangement" => expectation["work_arrangement"]
    }
  end

  defp adjust_benchmark(nil, _expectation), do: {nil, %{"applied" => false}}

  defp adjust_benchmark(%Benchmark{} = benchmark, nil), do: {benchmark, %{"applied" => false}}

  defp adjust_benchmark(%Benchmark{} = benchmark, %SalaryExpectation{} = expectation) do
    if is_integer(expectation.amount) and expectation.amount > 0 and
         is_integer(benchmark.min_amount) and is_integer(benchmark.max_amount) and
         expectation.currency == benchmark.currency do
      target = monthly_amount(expectation.amount, expectation.period)
      mid = div(benchmark.min_amount + benchmark.max_amount, 2)
      width = max(benchmark.max_amount - benchmark.min_amount, 1)
      max_shift = max(div(width, 10), 1)
      delta = target |> Kernel.-(mid) |> max(-max_shift) |> min(max_shift) |> round()
      new_min = max(benchmark.min_amount + delta, 1)
      new_max = max(benchmark.max_amount + delta, new_min + 1)
      new_median = max((benchmark.median_amount || mid) + delta, 1)

      adjusted = %{benchmark | min_amount: new_min, max_amount: new_max, median_amount: new_median}

      meta = %{
        "applied" => delta != 0,
        "self_reported" => true,
        "target_amount" => target,
        "target_currency" => expectation.currency,
        "period" => expectation.period,
        "shift" => delta,
        "max_shift" => max_shift,
        "note" =>
          "The self-reported salary expectation can move the evidence-based range by at most 10% of the benchmark band. It never replaces the benchmark."
      }

      {adjusted, meta}
    else
      {benchmark, %{"applied" => false, "self_reported" => true}}
    end
  end

  defp monthly_amount(amount, "annual") when is_integer(amount), do: div(amount, 12)
  defp monthly_amount(amount, _), do: amount

  defp expectation_view(nil), do: nil

  defp expectation_view(%SalaryExpectation{} = e) do
    %{
      "amount" => e.amount,
      "currency" => e.currency,
      "period" => e.period,
      "employment_type" => e.employment_type,
      "work_arrangement" => e.work_arrangement,
      "location_preference" => e.location_preference,
      "negotiable" => e.negotiable,
      "is_public" => e.is_public,
      "self_reported" => true
    }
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

  defp build_scenario(params, ev) do
    inference = (ev && ev.roles) || %{}
    suggested_roles = inference["roles"] || []

    suggested_role =
      case suggested_roles do
        [%{"role" => role} | _] -> role
        _ -> "software_engineer"
      end

    intel = Map.get(ev || %{}, :intel) || %{}

    assessed_seniority =
      case get_in(intel, ["seniority_assessment", "key"]) do
        key when is_binary(key) -> key
        _ -> nil
      end

    suggested_seniority =
      if assessed_seniority in values(@seniorities) do
        assessed_seniority
      else
        inference["seniority"] || "mid"
      end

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

  defp auto_detection(params) do
    %{
      "role_auto" => auto_value?(get(params, :role)),
      "seniority_auto" => auto_value?(get(params, :seniority))
    }
  end

  defp auto_value?(value), do: normalize(value) in [nil, "", "auto"]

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
    auto = (v.summary || %{})["auto_detection"] || %{"role_auto" => true, "seniority_auto" => true}

    %{
      "role" => if(auto["role_auto"] == false, do: v.selected_role, else: "auto"),
      "seniority" => if(auto["seniority_auto"] == false, do: v.seniority, else: "auto"),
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
