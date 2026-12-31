defmodule Ooll.DeveloperValuation.Evidence do
  @moduledoc """
  Extracts normalized, source-linked portfolio signals from existing stored
  GitHub profile, repository and activity data. No live GitHub call is made.
  Rubric scores are evidence summaries, not skill tests. Stars, followers and
  commit volume are never used as standalone proxies for developer value.
  The GitHub profile README repository (username/username) and README text are
  never used as evidence.
  """

  alias Ooll.DeveloperValuation.RoleInference
  alias Ooll.GitHub.Policy

  @window_days 180
  @practice_topics ~w(ci cd testing test tests docker devops lint pipeline infrastructure terraform kubernetes observability monitoring security)

  @categories [
    %{
      "key" => "project_depth",
      "label" => "Project depth",
      "weight" => 0.2,
      "note" => "Completeness and documentation of public projects."
    },
    %{
      "key" => "engineering_practice",
      "label" => "Engineering practice",
      "weight" => 0.2,
      "note" => "Release discipline and visible testing, CI or deployment topics."
    },
    %{
      "key" => "consistency",
      "label" => "Consistency and recency",
      "weight" => 0.2,
      "note" => "Activity across a 12-month window, not a short burst or lifetime commit count."
    },
    %{
      "key" => "technical_breadth",
      "label" => "Technical breadth and depth",
      "weight" => 0.15,
      "note" => "Languages evidenced by repositories. Shows use, not proficiency."
    },
    %{
      "key" => "open_source",
      "label" => "Open-source contribution",
      "weight" => 0.1,
      "note" => "Maintained releases and repositories forked by others. Popularity is not quality."
    },
    %{
      "key" => "product_evidence",
      "label" => "Product evidence",
      "weight" => 0.15,
      "note" => "Documented problems and versioned releases."
    }
  ]

  def categories, do: @categories
  def window_days, do: @window_days

  @doc """
  Builds signals and rubric scores. `repos` are stored repositories for the
  profile, `activities` are stored GitHub activity rows, `excluded_ids` are
  repository IDs the owner excluded and `professional` is the sanitized
  user-supplied professional context.
  """
  def extract(profile, repos, activities, excluded_ids, professional) do
    now = DateTime.utc_now(:second)
    excluded = MapSet.new(excluded_ids || [])
    login = String.downcase(profile.login || "")
    readme_ids = MapSet.new(for r <- repos, profile_readme?(r, login), do: r.id)

    # Activity rows that belong to the profile README repository are ignored
    # so that README content cannot influence the valuation.
    activities =
      Enum.reject(activities, fn a -> MapSet.member?(readme_ids, a.github_repository_id) end)

    active =
      Enum.reject(repos, fn r ->
        r.fork == true or MapSet.member?(excluded, r.id) or MapSet.member?(readme_ids, r.id)
      end)
    recent = Enum.filter(active, fn r -> recent?(r.pushed_at, now, @window_days) end)
    with_desc = Enum.filter(active, fn r -> meaningful_description?(r.description) end)

    quality_recent =
      Enum.filter(recent, fn r ->
        meaningful_description?(r.description) or (r.topics || []) != []
      end)

    documented =
      Enum.filter(active, fn r ->
        meaningful_description?(r.description) and (r.topics || []) != []
      end)

    commits = total_commits(activities)

    practice =
      Enum.filter(active, fn r ->
        Enum.any?(r.topics || [], fn t -> String.downcase(t) in @practice_topics end)
      end)

    languages =
      active
      |> Enum.map(& &1.language)
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.frequencies()

    max_lang = languages |> Map.values() |> Enum.max(fn -> 0 end)
    releases = Enum.filter(activities, fn a -> a.event_type == "release" end)
    forked = Enum.filter(active, fn r -> (r.forks_count || 0) > 0 end)
    cutoff365 = DateTime.add(now, -365 * 86_400, :second)

    active_months =
      months_in_window(
        Enum.map(activities, fn a -> a.source_created_at end) ++
          Enum.map(active, fn r -> r.pushed_at end),
        cutoff365
      )

    n_active = length(active)
    n_releases = length(releases)
    release_url = latest_release_url(releases) || profile.html_url
    release_time = latest_time(releases, now)
    release_payload = %{"releases" => n_releases}

    scores = %{
      "project_depth" =>
        weighted([
          {0.4, ratio(length(with_desc), 5)},
          {0.25, ratio(length(documented), 4)},
          {0.15, ratio(length(quality_recent), 3)},
          {0.2, ratio(commits, 60)}
        ]),
      "engineering_practice" =>
        weighted([
          {0.45, ratio(n_releases, 4)},
          {0.35, ratio(length(practice), 3)},
          {0.2, ratio(commits, 60)}
        ]),
      "consistency" =>
        weighted([
          {0.4, ratio(active_months, 6)},
          {0.25, ratio(length(quality_recent), 3)},
          {0.35, ratio(commits, 60)}
        ]),
      "technical_breadth" =>
        weighted([
          {0.5, ratio(map_size(languages), 5)},
          {0.5, ratio(max_lang, 3)}
        ]),
      "open_source" =>
        weighted([
          {0.6, ratio(n_releases, 4)},
          {0.4, ratio(length(forked), 2)}
        ]),
      "product_evidence" =>
        weighted([
          {0.5, ratio(length(documented), 4)},
          {0.35, ratio(n_releases, 4)},
          {0.15, ratio(commits, 60)}
        ])
    }

    index =
      @categories
      |> Enum.reduce(0.0, fn c, acc -> acc + c["weight"] * (scores[c["key"]] || 0) end)
      |> round()

    signals =
      [
        signal(
          "project_depth",
          "described_repositories",
          ratio(length(with_desc), 5),
          "#{length(with_desc)} public repositories have a meaningful description (at least 20 characters and 3 words, target: 5).",
          profile.html_url,
          now,
          %{
            "public_repositories" => n_active,
            "with_description" => length(with_desc),
            "with_meaningful_description" => length(with_desc)
          }
        ),
        signal(
          "project_depth",
          "documented_repositories",
          ratio(length(documented), 4),
          "#{length(documented)} public repositories have both a description and topics (target: 4).",
          profile.html_url,
          now,
          %{"with_description_and_topics" => length(documented)}
        ),
        signal(
          "project_depth",
          "recent_repositories",
          ratio(length(quality_recent), 3),
          "#{length(quality_recent)} public repositories with a meaningful description or topics had a push in the last #{@window_days} days.",
          profile.html_url,
          now,
          %{
            "recent_repositories" => length(recent),
            "recent_quality_repositories" => length(quality_recent)
          }
        ),
        signal(
          "engineering_practice",
          "release_discipline",
          ratio(n_releases, 4),
          "#{n_releases} public releases are stored for this profile (target: 4).",
          release_url,
          release_time,
          release_payload
        ),
        signal(
          "consistency",
          "commit_activity",
          ratio(commits, 60),
          "#{commits} commit(s) are recorded in stored activity events (target: 60).",
          profile.html_url,
          now,
          %{"commits" => commits}
        ),
        signal(
          "engineering_practice",
          "practice_topics",
          ratio(length(practice), 3),
          "#{length(practice)} repositories mention testing, CI, deployment or security topics (target: 3).",
          profile.html_url,
          now,
          %{"practice_repositories" => length(practice)}
        ),
        signal(
          "consistency",
          "active_months",
          ratio(active_months, 6),
          "Activity events span #{active_months} distinct month(s) in the last 12 months.",
          profile.html_url,
          now,
          %{"active_months" => active_months}
        ),
        signal(
          "technical_breadth",
          "languages_used",
          ratio(map_size(languages), 5),
          "#{map_size(languages)} language(s) appear across eligible repositories.",
          profile.html_url,
          now,
          %{"languages" => Map.keys(languages)}
        ),
        signal(
          "technical_breadth",
          "language_depth",
          ratio(max_lang, 3),
          "The most-used language appears in #{max_lang} repositories. This shows depth of use, not proficiency.",
          profile.html_url,
          now,
          %{"max_language_repositories" => max_lang}
        ),
        signal(
          "open_source",
          "release_contributions",
          ratio(n_releases, 2),
          "#{n_releases} published release(s) show maintained work.",
          release_url,
          release_time,
          release_payload
        ),
        signal(
          "open_source",
          "forked_repositories",
          ratio(length(forked), 2),
          "#{length(forked)} repositories were forked by others. Forks show attention, not quality.",
          profile.html_url,
          now,
          %{"forked_repositories" => length(forked)}
        ),
        signal(
          "product_evidence",
          "documented_problem",
          ratio(length(documented), 4),
          "#{length(documented)} repositories describe a problem and add topics (target: 4).",
          profile.html_url,
          now,
          %{"documented_repositories" => length(documented)}
        ),
        signal(
          "product_evidence",
          "versioned_releases",
          ratio(n_releases, 4),
          "#{n_releases} versioned release(s) are stored (target: 4).",
          release_url,
          release_time,
          release_payload
        )
      ] ++ professional_signals(professional)

    checks = [
      {"public repositories", n_active > 0},
      {"three or more repositories", n_active >= 3},
      {"stored activity events", activities != []},
      {"recent profile sync", recent?(profile.last_synced_at, now, 45)},
      {"release evidence", n_releases > 0},
      {"user-supplied professional context", professional_present?(professional)}
    ]

    passed = Enum.count(checks, fn {_name, ok?} -> ok? end)
    failed = for {name, false} <- checks, do: name

    confidence =
      cond do
        passed >= 5 -> "high"
        passed >= 3 -> "medium"
        true -> "low"
      end

    reason =
      "Confidence #{confidence}: #{passed} of 6 evidence checks passed." <>
        if(failed == [], do: "", else: " Missing: #{Enum.join(failed, ", ")}.")

    insufficient? = n_active == 0 and activities == [] and not professional_present?(professional)

    missing =
      List.flatten([
        if(activities == [],
          do: ["No stored GitHub activity events. Sync the profile activity to add consistency and release evidence."],
          else: []
        ),
        if(n_active == 0, do: ["No eligible public repositories are stored yet."], else: []),
        if(not professional_present?(professional),
          do: ["Professional context is empty. Years of experience and role history are user-supplied and raise confidence."],
          else: []
        ),
        [
          "The profile README repository (username/username) and README text are excluded from evidence.",
          "Source inspection covers public file names and selected repositories only. It does not run tests or prove code quality.",
          "Private repositories and private work are not visible and are not penalised.",
          "Live demo pages and deployment status are not verified from public metadata."
        ]
      ])

    gaps =
      for {ok?, text} <- [
            {scores["engineering_practice"] < 40,
             "Publish versioned releases and tag repositories with testing, CI or deployment practice."},
            {scores["product_evidence"] < 40,
             "Add clear descriptions and topics to your repositories, and cut versioned releases."},
            {scores["project_depth"] < 40,
             "Show at least four described public repositories, or add descriptions and topics to existing work."},
            {scores["consistency"] < 40,
             "Show steady work across more months. Avoid a single short burst."},
            {scores["technical_breadth"] < 40,
             "Show more languages or deeper use of one language across several repositories."},
            {not professional_present?(professional),
             "Add years of experience and role history. It raises confidence and is labelled user-supplied."}
          ],
          ok?,
          do: text

    strengths =
      for c <- @categories, (scores[c["key"]] || 0) >= 65 do
        "#{c["label"]}: #{scores[c["key"]]}/100. #{c["note"]}"
      end

    topics =
      active
      |> Enum.flat_map(fn r -> Enum.map(r.topics || [], &String.downcase/1) end)
      |> Enum.frequencies()
      |> Enum.sort_by(fn {_t, count} -> -count end)
      |> Enum.take(20)
      |> Map.new()

    repositories =
      active
      |> Enum.sort_by(fn r -> -((r.pushed_at && DateTime.to_unix(r.pushed_at)) || 0) end)
      |> Enum.take(6)
      |> Enum.map(fn r ->
        %{
          "name" => r.name,
          "full_name" => r.full_name,
          "url" => r.html_url,
          "description" => r.description,
          "language" => r.language,
          "topics" => r.topics || [],
          "stars" => r.stars_count || 0,
          "pushed_at" => iso(r.pushed_at)
        }
      end)

    role_suggestions = RoleInference.infer(active, activities, professional)

    %{
      signals: signals,
      roles: role_suggestions,
      categories: categories_map(scores),
      index: index,
      confidence: confidence,
      confidence_reason: reason,
      missing: missing,
      gaps: gaps,
      strengths: strengths,
      languages: languages,
      topics: topics,
      repositories: repositories,
      activity_count: length(activities),
      repository_count: n_active,
      insufficient?: insufficient?,
      professional: professional
    }
  end

  # Distinct months with activity or a repository push in the last 12 months.
  defp months_in_window(dates, cutoff) do
    dates
    |> Enum.filter(fn
      %DateTime{} = at -> DateTime.compare(at, cutoff) != :lt
      _ -> false
    end)
    |> Enum.map(fn at -> {at.year, at.month} end)
    |> Enum.uniq()
    |> length()
  end

  defp profile_readme?(repo, login) when is_binary(login) and login != "" do
    name = repo.name |> to_string() |> String.trim() |> String.downcase()
    full_name = repo.full_name |> to_string() |> String.trim() |> String.downcase()
    name == login or full_name == "#{login}/#{login}"
  end

  defp profile_readme?(_repo, _login), do: false

  defp signal(category, key, value, explanation, url, observed_at, payload) do
    %{
      category: category,
      signal_key: key,
      normalized_value: value,
      explanation: explanation,
      source_type: "github",
      source_url: url,
      observed_at: observed_at,
      confidence: "medium",
      evidence_payload: payload
    }
  end

  defp professional_signals(professional) when is_map(professional) do
    now = DateTime.utc_now(:second)

    rows =
      [
        {"years_experience",
         if(is_integer(professional["years_experience"]),
           do: "#{professional["years_experience"]} years of experience (user-supplied).",
           else: nil
         )},
        {"role_history", present_text(professional["role_history"], "Role history added by the developer.")},
        {"certifications",
         present_text(professional["certifications"], "Certifications added by the developer.")},
        {"portfolio_notes",
         present_text(professional["portfolio_notes"], "Portfolio context added by the developer.")},
        {"preferred_work_type",
         present_text(professional["preferred_work_type"], "Preferred work type added by the developer.")}
      ]
      |> Enum.reject(fn {_k, text} -> text in [nil, ""] end)

    Enum.map(rows, fn {key, text} ->
      %{
        category: "professional",
        signal_key: key,
        normalized_value: nil,
        explanation: text,
        source_type: "user",
        source_url: nil,
        observed_at: now,
        confidence: "medium",
        evidence_payload: %{"user_supplied" => true}
      }
    end)
  end

  defp professional_signals(_), do: []

  defp present_text(value, label) do
    if present?(value) do
      case Policy.sanitize(value, 400) do
        "" -> nil
        text -> "#{label} #{text}"
      end
    end
  end

  def professional_present?(p) when is_map(p) do
    years = p["years_experience"]
    year? = is_integer(years) and years > 0

    extra? =
      Enum.any?(~w(role_history certifications portfolio_notes preferred_work_type), fn k ->
        present?(p[k])
      end)

    year? or extra?
  end

  def professional_present?(_), do: false

  defp categories_map(scores) do
    Enum.reduce(@categories, %{}, fn c, acc ->
      Map.put(acc, c["key"], %{
        "label" => c["label"],
        "weight" => c["weight"],
        "note" => c["note"],
        "score" => scores[c["key"]] || 0
      })
    end)
  end

  defp weighted(pairs) do
    pairs
    |> Enum.reduce(0.0, fn {w, v}, acc -> acc + w * v end)
    |> Kernel.*(100)
    |> round()
  end

  defp ratio(n, d) when is_integer(n) and is_integer(d) and d > 0 do
    n / d |> max(0.0) |> min(1.0) |> Float.round(3)
  end

  defp ratio(_, _), do: 0.0

  defp recent?(nil, _now, _days), do: false

  defp recent?(%DateTime{} = at, %DateTime{} = now, days) do
    DateTime.compare(at, DateTime.add(now, -days * 86_400, :second)) != :lt
  end

  defp recent?(_, _, _), do: false

  defp present?(nil), do: false
  defp present?(""), do: false
  defp present?(s) when is_binary(s), do: String.trim(s) != ""
  defp present?(_), do: false

  # A short placeholder description is not real project documentation.
  defp meaningful_description?(desc) when is_binary(desc) do
    text = String.trim(desc)
    String.length(text) >= 20 and length(String.split(text, ~r/\s+/, trim: true)) >= 3
  end

  defp meaningful_description?(_), do: false

  defp total_commits(activities) when is_list(activities) do
    Enum.reduce(activities, 0, fn
      %{event_type: "pushed", payload: %{"count" => c}}, acc when is_integer(c) and c > 0 ->
        acc + c

      %{event_type: "pushed"}, acc ->
        acc + 1

      _, acc ->
        acc
    end)
  end

  defp total_commits(_), do: 0

  defp latest_release_url([a | _]), do: a.source_url
  defp latest_release_url(_), do: nil

  defp latest_time([a | _], default), do: a.source_created_at || default
  defp latest_time(_, default), do: default

  defp iso(nil), do: nil
  defp iso(%DateTime{} = d), do: DateTime.to_iso8601(d)
end
