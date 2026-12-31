defmodule Ooll.DeveloperValuation.Intel do
  @moduledoc """
  Ownership analysis, fixed-weight competency scoring, seniority assessment
  and hiring signal. It combines stored repository metadata with optional live
  GitHub context (source file names, merged pull requests, fork commits).
  Missing evidence is marked "Insufficient public evidence" and never invented.
  Commit counts are only a small corroborating activity signal, never a standalone productivity metric.
  """

  @competencies [
    %{
      "key" => "original_engineering_contributions",
      "label" => "Original engineering contributions",
      "weight" => 0.25,
      "note" => "Original repositories with real implementation, verified fork changes and merged pull requests."
    },
    %{
      "key" => "backend_api",
      "label" => "Backend & API engineering",
      "weight" => 0.15,
      "note" => "Backend languages, API topics and route, controller or handler files."
    },
    %{
      "key" => "frontend_engineering",
      "label" => "Frontend engineering",
      "weight" => 0.10,
      "note" => "Frontend languages, UI topics and component or style files."
    },
    %{
      "key" => "database_engineering",
      "label" => "Database engineering",
      "weight" => 0.10,
      "note" => "Migrations, schemas, SQL and data model signals."
    },
    %{
      "key" => "system_architecture",
      "label" => "System architecture",
      "weight" => 0.10,
      "note" => "Service boundaries, monorepo layout, architecture notes and language spread."
    },
    %{
      "key" => "devops_infrastructure",
      "label" => "DevOps & infrastructure",
      "weight" => 0.10,
      "note" => "CI, containers, infrastructure as code and deployment configuration."
    },
    %{
      "key" => "security_testing_reliability",
      "label" => "Security, testing & reliability",
      "weight" => 0.10,
      "note" => "Test suites, CI checks and visible security practice."
    },
    %{
      "key" => "problem_solving_product",
      "label" => "Problem-solving & product implementation",
      "weight" => 0.10,
      "note" => "Documented projects, recent work, releases and shipped features."
    }
  ]

  @signals %{
    "backend_api" => %{
      "langs" => ~w(elixir go python java ruby php rust c# scala kotlin clojure),
      "topics" => ~w(api rest graphql grpc phoenix rails django flask express postgresql microservices backend server),
      "keywords" => ["backend", "back-end", "api", "server", "microservice", "graphql", "phoenix", "rails", "django", "endpoint"],
      "paths" => ["routes/", "controllers/", "controller.", "api/", "graphql", "grpc", "handlers/", "handler.", "server.", "endpoints/", "resolver"]
    },
    "frontend_engineering" => %{
      "langs" => ~w(javascript typescript html css scss sass vue svelte astro),
      "topics" => ~w(react vue angular svelte nextjs nuxt tailwind css frontend ui),
      "keywords" => ["frontend", "front-end", "react", "vue", "svelte", "next.js", "tailwind", "web app", "dashboard", "ui"],
      "paths" => [".jsx", ".tsx", ".vue", ".svelte", "components/", "pages/", "styles/", ".css", "tailwind", "next.config", "vite.config"]
    },
    "database_engineering" => %{
      "langs" => ~w(sql plsql),
      "topics" => ~w(database postgres postgresql mysql mongodb sqlite sql redis database-design ecto),
      "keywords" => ["database", "sql", "postgres", "migration", "schema", "data model"],
      "paths" => ["migration", ".sql", "schema.prisma", "schema.rb", "models.py", "models/", "database", "seeds", "alembic", "knexfile", "ormconfig"]
    },
    "system_architecture" => %{
      "langs" => [],
      "topics" => ~w(architecture microservices microservice distributed system-design monorepo ddd event-driven platform kubernetes),
      "keywords" => ["architecture", "microservice", "platform", "distributed", "monorepo", "system design"],
      "paths" => ["services/", "service/", "apps/", "packages/", "workspaces/", "microservices", "architecture", "adr/", "docker-compose", "nx.json", "turbo.json", "pnpm-workspace", "monorepo"]
    },
    "devops_infrastructure" => %{
      "langs" => ~w(dockerfile hcl shell nix yaml),
      "topics" => ~w(docker kubernetes terraform devops ci cd ci-cd aws gcp azure infrastructure deployment ansible sre observability),
      "keywords" => ["devops", "kubernetes", "terraform", "infrastructure", "deployment", "docker", "ci/cd", "pipeline", "monitoring"],
      "paths" => ["dockerfile", "docker-compose", "compose.y", ".github/workflows", "k8s/", "kubernetes/", "helm/", "chart.yaml", "terraform", ".tf", "ansible", "playbook", "fly.toml", "render.yaml", "procfile", "vercel.json", "netlify.toml", ".gitlab-ci", "jenkinsfile", "deploy", "infra/", "serverless.yml"]
    },
    "security_testing_reliability" => %{
      "langs" => [],
      "topics" => ~w(testing test tdd security ci-cd ci quality linting code-review),
      "keywords" => ["test", "security", "auth", "authentication", "reliability", "quality"],
      "paths" => ["test/", "tests/", "spec/", "_test.", ".test.", ".spec.", "workflows/", "codeql", "dependabot", "security", ".env.example", "auth", "middleware", "audit", "snyk", "trivy"]
    }
  }

  @questions %{
    "original_engineering_contributions" => [
      "Walk me through an original project you built and the main design decisions you made.",
      "Which part of your original repositories are you most proud of, and what would you change now?"
    ],
    "backend_api" => [
      "How do you design and version a public API? Show one example from your work.",
      "How do you handle authentication, validation and error responses in an API you built?"
    ],
    "frontend_engineering" => [
      "How do you structure a frontend feature for accessibility, state and performance?",
      "Describe a UI performance problem you found and how you fixed it."
    ],
    "database_engineering" => [
      "How do you design a schema and its migrations for a growing feature?",
      "Describe a slow query or data model problem you diagnosed and fixed."
    ],
    "system_architecture" => [
      "Draw the architecture of your largest public project and explain the trade-offs.",
      "How would you split one of your projects into services, and when would you avoid doing that?"
    ],
    "devops_infrastructure" => [
      "Describe your deployment pipeline from commit to production.",
      "How do you monitor and roll back a bad deployment?"
    ],
    "security_testing_reliability" => [
      "What do you test, and how do you decide what not to test?",
      "How do you handle secrets and security checks in a repository?"
    ],
    "problem_solving_product" => [
      "Pick a problem you shipped a solution for. How did you define success?",
      "How do you decide what to build first when requirements are unclear?"
    ]
  }

  @generic_questions [
    "Walk me through a project you are proud of, end to end.",
    "Tell me about a hard bug you fixed and how you found it.",
    "How do you decide what to test, and how do you review code?",
    "Describe a time you received feedback on your code and changed your approach."
  ]

  def competencies, do: @competencies
  def questions, do: @questions

  @doc """
  Builds ownership, competency scores, seniority assessment and hiring signal.
  `repos` are repository structs (fork flag set). `context` may contain live
  keys: "live", "fetched_at", "prs", "source", "fork_commit_counts",
  "contributors", "excluded_ids".
  """
  def analyze(login, repos, activities, context, professional \\ %{}) do
    login = to_string(login || "") |> String.downcase()
    repos = repos || []
    activities = activities || []
    context = context || %{}
    excluded = MapSet.new(context["excluded_ids"] || [])

    usable =
      Enum.reject(repos, fn r ->
        r.fork == true or MapSet.member?(excluded, r.id) or profile_readme?(r, login)
      end)

    forks =
      Enum.filter(repos, fn r ->
        r.fork == true and not MapSet.member?(excluded, r.id) and not profile_readme?(r, login)
      end)

    originals = usable
    source = context["source"] || %{}
    prs = context["prs"] || []
    live? = context["live"] == true
    now = DateTime.utc_now(:second)

    ownership = ownership(originals, forks, prs, source, context)

    comps =
      [
        score_original(login, originals, ownership, source, live?),
        score_domain("backend_api", originals, source, context, live?),
        score_domain("frontend_engineering", originals, source, context, live?),
        score_domain("database_engineering", originals, source, context, live?),
        score_domain(
          "system_architecture",
          originals,
          source,
          context,
          live?,
          architecture_extra(originals, context)
        ),
        score_domain("devops_infrastructure", originals, source, context, live?),
        score_domain(
          "security_testing_reliability",
          originals,
          source,
          context,
          live?,
          source_flag_extra(originals, source, "tests", "test_files")
        ),
        score_product(originals, activities, prs, source, now, live?)
      ]
      |> order_competencies()

    technical_score = technical_score(comps)

    assessment =
      seniority_assessment(technical_score, ownership, originals, activities, professional, live?)

    %{
      "ownership" => ownership,
      "competencies" => comps,
      "technical_score" => technical_score,
      "seniority_assessment" => assessment,
      "strengths" => strengths(comps, ownership),
      "gaps" => gaps(comps, live?, context),
      "hiring" => hiring(technical_score, comps, live?),
      "live" => %{
        "live" => live?,
        "fetched_at" => context["fetched_at"],
        "source_repos_inspected" => context["source_repos_inspected"] || 0,
        "merged_prs" => length(prs),
        "note" =>
          if(live?,
            do: "Fresh public GitHub data was fetched for this report.",
            else:
              "Live GitHub data was not available for this report. Stored repository metadata and stored activity were used instead."
          )
      }
    }
  end

  # ---------------------------------------------------------------- ownership

  defp ownership(originals, forks, prs, source, context) do
    original_rows =
      Enum.map(originals, fn r ->
        src = Map.get(source, r.full_name, %{})
        docs? = src["docs_only"] == true
        described? = meaningful_description?(r.description)
        topics? = (r.topics || []) != []

        credit =
          cond do
            docs? -> 0.25
            described? -> 1.0
            topics? -> 0.75
            true -> 0.4
          end

        %{
          "repo" => r.full_name,
          "url" => r.html_url,
          "type" => if(docs?, do: "docs", else: "original"),
          "credit" => credit,
          "evidence" =>
            cond do
              docs? ->
                "Documentation-only repository: collaboration credit only."

              described? ->
                "Original repository: " <> String.trim(to_string(r.description))

              topics? ->
                "Original repository with topics but no meaningful description: reduced credit."

              true ->
                "Original repository with no meaningful description or topics: low credit."
            end
        }
      end)

    fork_counts = context["fork_commit_counts"] || %{}
    fork_diffs = context["fork_diffs"] || %{}

    fork_rows =
      Enum.map(forks, fn r ->
        commits = Map.get(fork_counts, r.full_name, 0)
        diff = Map.get(fork_diffs, r.full_name, %{})
        files = diff["files"] || 0
        lines = diff["lines"] || 0
        paths = diff["paths"] || []
        credit = if commits > 0, do: min(0.9, 0.25 + commits * 0.15), else: 0.05

        evidence =
          cond do
            commits > 0 and lines > 0 ->
              "Fork with #{commits} code commit(s) by the developer, changing #{files} code file(s) and #{lines} line(s) (added or removed). Verified diff paths: #{Enum.join(Enum.take(paths, 3), ", ")}. Credit for the verified changes only."

            commits > 0 ->
              "Fork with #{commits} commit(s) by the developer, but no readable code diff was returned: small credit only."

            true ->
              "Fork with no verified code changes by the developer: near-zero credit. Docs-only or empty fork commits do not count."
          end

        %{
          "repo" => r.full_name,
          "url" => r.html_url,
          "type" => if(commits > 0, do: "fork_delta", else: "fork"),
          "credit" => Float.round(credit * 1.0, 2),
          "evidence" => evidence
        }
      end)

    pr_rows =
      prs
      |> Enum.reject(fn p -> p["docs_only"] == true end)
      |> Enum.take(12)
      |> Enum.map(fn p ->
        %{
          "repo" => p["repo"],
          "url" => p["url"],
          "type" => "merged_pr",
          "credit" => 0.6,
          "evidence" => "Merged pull request: " <> (p["title"] || "untitled")
        }
      end)

    docs_count = Enum.count(original_rows, fn r -> r["type"] == "docs" end)
    original_count = length(original_rows) - docs_count
    fork_delta_count = Enum.count(fork_rows, fn r -> r["type"] == "fork_delta" end)
    total_slots = length(original_rows) + length(forks)

    # Forks with no verified own changes do not count against the developer.
    # Only original work and verified fork changes form the ownership share.
    delta_rows = Enum.filter(fork_rows, fn r -> r["type"] == "fork_delta" end)
    own_slots = length(original_rows) + length(delta_rows)

    own_ratio =
      if own_slots > 0 do
        credit =
          Enum.sum(Enum.map(original_rows, fn r -> r["credit"] end)) +
            Enum.sum(Enum.map(delta_rows, fn r -> r["credit"] end))

        Float.round(min(credit / own_slots, 1.0) * 1.0, 2)
      else
        0.0
      end

    summary =
      cond do
        total_slots == 0 and pr_rows == [] ->
          "No original repository or merged pull request evidence was found."

        total_slots == 0 ->
          "#{length(pr_rows)} merged pull request contribution(s) to other projects."

        true ->
          "#{original_count} original repositor#{if original_count == 1, do: "y", else: "ies"}, #{docs_count} documentation-only, #{length(forks)} fork(s) (#{fork_delta_count} with verified own changes), #{length(pr_rows)} merged pull request(s). Original work share: #{round(own_ratio * 100)}%."
      end

    %{
      "original_count" => original_count,
      "docs_only_count" => docs_count,
      "fork_count" => length(forks),
      "fork_delta_count" => fork_delta_count,
      "merged_pr_count" => length(pr_rows),
      "own_ratio" => own_ratio,
      "original_work_percent" => round(own_ratio * 100),
      "contributions" => Enum.take(original_rows ++ fork_rows ++ pr_rows, 24),
      "summary" => summary,
      "note" =>
        "Forks get credit only for verified code diffs made by the developer. The profile README repository is excluded. Commit counts are not used as a productivity metric."
    }
  end

  # ---------------------------------------------------------------- scoring

  defp score_original(_login, originals, ownership, source, live?) do
    code_originals =
      Enum.count(originals, fn r -> Map.get(source, r.full_name, %{})["docs_only"] != true end)

    described =
      Enum.count(originals, fn r -> meaningful_description?(r.description) end)

    substantive =
      Enum.count(originals, fn r -> substantive_repo?(r) end)

    checked =
      Enum.count(originals, fn r -> Map.get(source, r.full_name, %{})["available"] == true end)

    verified =
      Enum.count(originals, fn r ->
        src = Map.get(source, r.full_name, %{})
        src["available"] == true and (src["code_files"] || 0) > 0
      end)

    code_read =
      Enum.count(originals, fn r ->
        src = Map.get(source, r.full_name, %{})
        samples = src["code_samples"] || %{}
        (samples["files_read"] || 0) > 0 and (samples["lines"] || 0) > 0
      end)

    functions_found =
      Enum.reduce(originals, 0, fn r, acc ->
        src = Map.get(source, r.full_name, %{})
        acc + ((src["code_samples"] || %{})["functions"] || 0)
      end)

    pr_n = ownership["merged_pr_count"]
    delta = ownership["fork_delta_count"]

    if code_originals == 0 and pr_n == 0 and delta == 0 do
      insufficient("original_engineering_contributions", "low")
    else
      base =
        combine([
          {0.2, ratio(code_originals, 6)},
          {0.2, ratio(described, 4)},
          {0.2, ratio(verified, 4)},
          {0.15, if(checked > 0, do: ratio(verified, checked), else: nil)},
          {0.15, ratio(pr_n, 5)},
          {0.1, ratio(delta, 2)}
        ]) || 0

      score = min(100, base + if(verified >= 2 and substantive >= 2, do: 8, else: 0) + if(functions_found > 0, do: 4, else: 0))

      evidence =
        [
          "#{code_originals} original public repositor#{if code_originals == 1, do: "y", else: "ies"} (forks, README and documentation-only work excluded).",
          if(described > 0,
            do: "#{described} original repositor#{if described == 1, do: "y", else: "ies"} have a meaningful description.",
            else: nil
          ),
          if(verified > 0,
            do: "Source files verified in #{verified} original repositor#{if verified == 1, do: "y", else: "ies"}.",
            else: nil
          ),
          if(code_read > 0,
            do: "Read source code in #{code_read} repositor#{if code_read == 1, do: "y", else: "ies"} (#{functions_found} function, class or module definitions found).",
            else: nil
          ),
          if(pr_n > 0,
            do: "#{pr_n} merged pull request(s) credited to other projects.",
            else: nil
          ),
          if(delta > 0, do: "#{delta} fork(s) with verified own changes.", else: nil)
        ]
        |> Enum.reject(&is_nil/1)
        |> Enum.take(3)

      confidence =
        cond do
          live? and verified >= 2 and (pr_n > 0 or code_originals >= 3) and code_read > 0 -> "high"
          live? or verified >= 1 or pr_n > 0 or code_originals >= 2 or code_read > 0 -> "medium"
          true -> "low"
        end

      competency("original_engineering_contributions", score, confidence, evidence)
    end
  end

  defp score_domain(key, originals, source, _context, live?, extra_pairs \\ []) do
    sig = Map.fetch!(@signals, key)

    # A repository without a meaningful description or topics shows no
    # documented domain evidence. Bare repository names do not count.
    originals = Enum.filter(originals, &substantive_repo?/1)

    acc =
      Enum.reduce(originals, %{lang: [], topic: [], keyword: [], path: [], checked: 0, paths: []}, fn r, acc ->
        src = Map.get(source, r.full_name, %{})
        available? = src["available"] == true
        paths = if available?, do: src["sample_paths"] || [], else: []
        topics = (r.topics || []) |> Enum.map(&String.downcase/1)
        lang = String.downcase(r.language || "")

        text =
          [r.name, r.description]
          |> Enum.reject(&(&1 in [nil, ""]))
          |> Enum.join(" ")
          |> String.downcase()

        l_hit = Enum.any?(sig["langs"], fn l -> l == lang end)
        t_hit = Enum.any?(topics, fn t -> t in sig["topics"] end)
        k_hit = Enum.any?(sig["keywords"], fn k -> String.contains?(text, k) end)
        matched_paths = Enum.filter(paths, fn p -> Enum.any?(sig["paths"], fn pat -> String.contains?(p, pat) end) end)

        %{
          lang: if(l_hit, do: [r | acc.lang], else: acc.lang),
          topic: if(t_hit, do: [r | acc.topic], else: acc.topic),
          keyword: if(k_hit, do: [r | acc.keyword], else: acc.keyword),
          path: if(matched_paths != [], do: [r | acc.path], else: acc.path),
          checked: if(available?, do: acc.checked + 1, else: acc.checked),
          paths: acc.paths ++ Enum.map(matched_paths, fn p -> {r.full_name, p} end)
        }
      end)

    union = Enum.uniq(acc.lang ++ acc.topic ++ acc.keyword ++ acc.path)

    if union == [] do
      insufficient(key, "low")
    else
      # Absolute targets: more repositories never lower a score. A single small
      # repository cannot reach a high score on its own because the final score
      # is scaled by repository volume.
      path_repos = length(Enum.uniq_by(acc.paths, fn {repo, _path} -> repo end))
      path_pair = if acc.checked > 0, do: {0.3, ratio(path_repos, 2)}, else: nil

      base =
        combine([
          {0.35, ratio(length(union), 3)},
          {0.2, if(sig["langs"] != [], do: ratio(length(acc.lang), 2), else: nil)},
          {0.15, ratio(length(Enum.uniq(acc.topic ++ acc.keyword)), 3)},
          path_pair
        ] ++ extra_pairs) || 0

      # The bonus needs signals from at least two repositories. One repository
      # does not get the full bonus.
      bonus =
        if length(originals) >= 2 do
          min(Enum.count([acc.lang, acc.topic, acc.keyword, acc.path], fn list -> list != [] end) * 5, 15)
        else
          0
        end

      # Volume factor: one repository scores at most one third, two at most two
      # thirds, three or more keep the full score.
      volume = ratio(length(originals), 3)
      score = round(min(100, (base + bonus) * volume))

      evidence =
        [
          path_evidence(acc.paths),
          if(acc.topic != [], do: "Topics such as #{topic_samples(acc.topic, sig["topics"])} appear in public repositories.", else: nil),
          if(acc.lang != [], do: "#{lang_samples(acc.lang)} appear in original repositories.", else: nil),
          if(acc.keyword != [] and acc.topic == [], do: "Repository names or descriptions mention #{keyword_samples(acc.keyword)}.", else: nil)
        ]
        |> Enum.reject(&(&1 in [nil, ""]))
        |> Enum.take(3)

      confidence =
        cond do
          live? and acc.checked >= 2 and acc.path != [] -> "high"
          live? and (acc.checked >= 1 or length(union) >= 2) -> "medium"
          live? or length(union) >= 2 -> "medium"
          true -> "low"
        end

      competency(key, score, confidence, evidence)
    end
  end

  defp architecture_extra(originals, _context) do
    langs =
      originals
      |> Enum.map(& &1.language)
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.uniq()
      |> length()

    [
      {0.2, ratio(length(originals), 5)},
      {0.15, ratio(langs, 4)}
    ]
  end

  defp source_flag_extra(originals, source, flag, _count_key) do
    checked = Enum.count(originals, fn r -> Map.get(source, r.full_name, %{})["available"] == true end)

    with_repo = Enum.count(originals, fn r -> get_in(source, [r.full_name, "flags", flag]) == true end)

    if checked > 0 do
      [{0.25, ratio(with_repo, checked)}]
    else
      []
    end
  end

  defp score_product(originals, activities, prs, _source, now, _live?) do
    n = length(originals)
    commits = total_commits(activities)

    recent =
      Enum.count(originals, fn r ->
        recent?(r.pushed_at, now, 180) and
          (meaningful_description?(r.description) or (r.topics || []) != [])
      end)

    documented =
      Enum.count(originals, fn r ->
        meaningful_description?(r.description) and (r.topics || []) != []
      end)

    releases = Enum.count(activities, fn a -> a.event_type == "release" end)
    pr_n = length(prs)

    if recent == 0 and documented == 0 and releases == 0 and pr_n == 0 and commits == 0 do
      insufficient("problem_solving_product", "low")
    else
      base =
        combine([
          {0.3, ratio(documented, 4)},
          {0.2, ratio(recent, 3)},
          {0.25, ratio(releases, 4)},
          {0.15, ratio(commits, 60)},
          {0.1, ratio(pr_n, 3)}
        ]) || 0

      score = min(100, base + min(Enum.count([recent > 0, documented > 0, releases > 0, commits >= 30, pr_n > 0], & &1) * 4, 12))
      # Expose merged PR credit even when no repositories exist.
      score = if n == 0 and pr_n > 0, do: max(score, 30), else: score

      evidence =
        [
          "#{recent} public repositor#{if recent == 1, do: "y", else: "ies"} with a meaningful description or topics were pushed in the last 180 days.",
          if(releases > 0, do: "#{releases} release(s) published.", else: nil),
          if(documented > 0, do: "#{documented} described repositories with topics.", else: nil),
          if(commits > 0, do: "#{commits} commit(s) recorded in activity events.", else: nil),
          if(pr_n > 0, do: "#{pr_n} merged pull request(s) shipped to other projects.", else: nil)
        ]
        |> Enum.reject(&is_nil/1)
        |> Enum.take(3)

      confidence =
        cond do
          documented >= 2 and recent >= 1 and (releases > 0 or pr_n > 0) -> "high"
          length(evidence) >= 2 -> "medium"
          true -> "low"
        end

      competency("problem_solving_product", score, confidence, evidence)
    end
  end

  defp competency(key, score, confidence, evidence) when is_integer(score) do
    meta = Enum.find(@competencies, fn c -> c["key"] == key end) || %{}

    %{
      "key" => key,
      "label" => meta["label"] || key,
      "weight" => meta["weight"] || 0.0,
      "note" => meta["note"],
      "score" => score,
      "confidence" => confidence,
      "evidence" => Enum.take(evidence, 3)
    }
  end

  defp insufficient(key, confidence) do
    meta = Enum.find(@competencies, fn c -> c["key"] == key end) || %{}

    %{
      "key" => key,
      "label" => meta["label"] || key,
      "weight" => meta["weight"] || 0.0,
      "note" => meta["note"],
      "score" => nil,
      "confidence" => confidence,
      "evidence" => ["Insufficient public evidence"]
    }
  end

  defp order_competencies(comps) do
    Enum.map(@competencies, fn meta ->
      Enum.find(comps, fn c -> c["key"] == meta["key"] end) || insufficient(meta["key"], "low")
    end)
  end

  defp technical_score(comps) do
    scored = Enum.filter(comps, fn c -> is_integer(c["score"]) and is_number(c["weight"]) end)
    weighted = Enum.filter(comps, fn c -> is_number(c["weight"]) end)
    weight_sum = Enum.reduce(weighted, 0.0, fn c, acc -> acc + c["weight"] end)

    if scored == [] or weight_sum <= 0 do
      nil
    else
      # Missing evidence counts as zero. It is never renormalised so that a
      # small scored part fills the whole score.
      value =
        Enum.reduce(scored, 0.0, fn c, acc -> acc + c["weight"] * c["score"] end) / weight_sum

      round(min(max(value, 0.0), 100.0))
    end
  end

  # ---------------------------------------------------------------- seniority

  defp seniority_assessment(nil, _ownership, _originals, _activities, _professional, _live?) do
    %{
      "classification" => "Insufficient public evidence",
      "key" => nil,
      "points" => 0,
      "justification" =>
        "There is not enough public evidence to classify seniority. Add public repositories, work history or merged pull requests.",
      "factors" => []
    }
  end

  defp seniority_assessment(score, ownership, originals, activities, professional, _live?) do
    months = active_months(activities, originals)
    years = professional["years_experience"]

    score_band =
      cond do
        score >= 78 -> 4
        score >= 62 -> 3
        score >= 46 -> 2
        score >= 30 -> 1
        true -> 0
      end

    ownership_band =
      cond do
        ownership["original_work_percent"] >= 70 and ownership["original_count"] >= 2 -> 2
        ownership["original_work_percent"] >= 50 and ownership["original_count"] >= 2 -> 1
        true -> 0
      end

    scale = length(originals) + ownership["merged_pr_count"]

    scale_band =
      cond do
        scale >= 8 -> 2
        scale >= 4 -> 1
        true -> 0
      end

    consistency_band =
      cond do
        months >= 8 and length(originals) >= 2 -> 2
        months >= 4 -> 1
        true -> 0
      end

    contribution_band =
      if ownership["merged_pr_count"] >= 2 or ownership["fork_delta_count"] >= 2, do: 1, else: 0

    points = score_band + ownership_band + scale_band + consistency_band + contribution_band

    point_tier =
      cond do
        points >= 9 -> 4
        points >= 7 -> 3
        points >= 5 -> 2
        points >= 3 -> 1
        true -> 0
      end

    # Volume gate: the classification cannot go above what the portfolio size
    # supports. One repository ranks at most Junior. Two rank at most Mid.
    # Strong Mid needs 4, Senior needs 6 and Lead needs 8 repos plus PRs.
    max_tier =
      cond do
        scale >= 8 -> 4
        scale >= 6 -> 3
        scale >= 4 -> 2
        scale >= 2 -> 1
        true -> 0
      end

    {classification, key} =
      Enum.at(
        [
          {"Junior", "junior"},
          {"Mid", "mid"},
          {"Strong Mid", "strong_mid"},
          {"Senior", "senior"},
          {"Lead / Principal", "lead"}
        ],
        min(point_tier, max_tier)
      )

    justification =
      "#{classification}: overall technical score #{score}/100, #{ownership["original_count"]} original repositor#{if ownership["original_count"] == 1, do: "y", else: "ies"}, original work share #{ownership["original_work_percent"]}%, #{ownership["merged_pr_count"]} merged pull request(s) and activity in #{months} month(s) in the last year."

    factors =
      [
        "Technical competency score: #{score}/100.",
        "Ownership: #{ownership["original_work_percent"]}% original work share across #{ownership["original_count"]} original repo(s), #{ownership["fork_count"]} fork(s) and #{ownership["merged_pr_count"]} merged PR(s).",
        "Consistency: activity in #{months} distinct month(s) over the last 12 months.",
        if(is_integer(years) and years > 0,
          do: "Self-reported experience: #{years} year(s) (user-supplied, not verified from code).",
          else: nil
        )
      ]
      |> Enum.reject(&is_nil/1)
      |> Enum.take(5)

    %{
      "classification" => classification,
      "key" => key,
      "points" => points,
      "justification" => justification,
      "factors" => factors
    }
  end

  # ---------------------------------------------------------------- narrative

  defp strengths(comps, ownership) do
    strong =
      comps
      |> Enum.filter(fn c -> is_integer(c["score"]) and c["score"] >= 60 end)
      |> Enum.sort_by(fn c -> -c["score"] end)
      |> Enum.map(fn c -> "#{c["label"]}: #{c["score"]}/100 (#{c["confidence"]} confidence)." end)

    ownership_line =
      if ownership["original_work_percent"] >= 70 and ownership["original_count"] >= 2 do
        "Strong original ownership: #{ownership["original_work_percent"]}% original work share across #{ownership["original_count"]} original repositor#{if ownership["original_count"] == 1, do: "y", else: "ies"}."
      end

    [ownership_line | strong]
    |> Enum.reject(&is_nil/1)
    |> Enum.take(6)
  end

  defp gaps(comps, live?, context) do
    comp_gaps =
      comps
      |> Enum.filter(fn c -> not is_integer(c["score"]) or c["score"] < 45 end)
      |> Enum.map(fn c ->
        if is_integer(c["score"]) do
          "Limited public evidence for #{String.downcase(c["label"])} (score #{c["score"]}/100)."
        else
          "#{c["label"]}: insufficient public evidence."
        end
      end)

    live_gap =
      if live? do
        nil
      else
        "Live GitHub data was not available on this run, so source files and merged pull requests were not inspected. Re-run when GitHub is reachable."
      end

    source_gap =
      if live? and (context["source_repos_inspected"] || 0) == 0 do
        "No source file tree could be inspected for the selected repositories."
      else
        nil
      end

    [live_gap, source_gap | comp_gaps]
    |> Enum.reject(&is_nil/1)
    |> Enum.take(7)
  end

  defp hiring(nil, _comps, _live?) do
    %{
      "recommendation" => "Insufficient public evidence",
      "summary" =>
        "There is not enough public evidence for a hiring recommendation. Ask the candidate for repositories, private work examples or a practical exercise.",
      "next_step" => "Use a general technical interview or a take-home task before a hiring decision.",
      "interview_questions" => @generic_questions,
      "note" => "Decision support only. Do not use this report to auto-reject candidates."
    }
  end

  defp hiring(score, comps, _live?) do
    recommendation =
      cond do
        score >= 68 -> "Recommend a technical interview"
        score >= 48 -> "Interview with focused probes"
        true -> "Limited public evidence"
      end

    sorted =
      comps
      |> Enum.filter(fn c -> is_integer(c["score"]) end)
      |> Enum.sort_by(fn c -> -c["score"] end)

    strong = Enum.take(sorted, 2)

    weak =
      comps
      |> Enum.sort_by(fn c -> c["score"] || 0 end)
      |> Enum.take(2)

    keys =
      (Enum.map(strong, fn c -> c["key"] end) ++ Enum.map(weak, fn c -> c["key"] end))
      |> Enum.uniq()
      |> Enum.take(5)

    questions =
      keys
      |> Enum.flat_map(fn key -> Enum.take(Map.get(@questions, key, []), 1) end)
      |> Enum.take(5)

    questions =
      if length(questions) < 3 do
        questions ++ @generic_questions
      else
        questions
      end
      |> Enum.uniq()
      |> Enum.take(5)

    strongest = strong |> Enum.map(fn c -> "#{String.downcase(c["label"])} (#{c["score"]}/100)" end) |> Enum.join(", ")

    weakest =
      weak
      |> Enum.map(fn c ->
        if is_integer(c["score"]),
          do: "#{String.downcase(c["label"])} (#{c["score"]}/100)",
          else: "#{String.downcase(c["label"])} (insufficient evidence)"
      end)
      |> Enum.join(", ")

    %{
      "recommendation" => recommendation,
      "summary" => "Overall technical score #{score}/100. Strongest signals: #{strongest}. Weakest signals: #{weakest}.",
      "next_step" =>
        if(score >= 48,
          do: "Probe the weakest signals above in a technical interview before any hiring decision.",
          else: "Collect more evidence (private work walkthrough, take-home or references) before a hiring decision."
        ),
      "interview_questions" => questions,
      "note" => "Decision support only. Do not use this report to auto-reject candidates."
    }
  end

  # ---------------------------------------------------------------- helpers

  defp combine(pairs) do
    kept =
      pairs
      |> Enum.reject(&is_nil/1)
      |> Enum.filter(fn {_w, v} -> is_number(v) end)
    total = Enum.reduce(kept, 0.0, fn {w, _}, acc -> acc + w end)

    if kept == [] or total <= 0 do
      nil
    else
      value = Enum.reduce(kept, 0.0, fn {w, v}, acc -> acc + w * v end) / total
      round(min(max(value, 0.0), 1.0) * 100)
    end
  end

  defp ratio(n, d) when is_integer(n) and is_integer(d) and d > 0 do
    min(max(n / d, 0.0), 1.0)
  end

  defp ratio(_, _), do: 0.0

  defp path_evidence([]), do: nil

  defp path_evidence(pairs) do
    samples =
      pairs
      |> Enum.uniq()
      |> Enum.take(2)
      |> Enum.map(fn {repo, path} -> "#{path} in #{repo}" end)
      |> Enum.join(", ")

    "Matched files: #{samples}."
  end

  defp topic_samples(repos, wanted) do
    repos
    |> Enum.flat_map(fn r -> Enum.map(r.topics || [], &String.downcase/1) end)
    |> Enum.filter(fn t -> t in wanted end)
    |> Enum.uniq()
    |> Enum.take(3)
    |> Enum.map(fn t -> "##{t}" end)
    |> Enum.join(", ")
    |> case do
      "" -> "repository topics"
      text -> text
    end
  end

  defp lang_samples(repos) do
    repos
    |> Enum.map(fn r -> r.language end)
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.uniq()
    |> Enum.take(3)
    |> Enum.join(", ")
    |> case do
      "" -> "Languages"
      text -> text
    end
  end

  defp keyword_samples(repos) do
    repos
    |> Enum.take(2)
    |> Enum.map(fn r -> r.name || "repository" end)
    |> Enum.join(", ")
  end

  defp active_months(activities, repos) do
    cutoff = DateTime.add(DateTime.utc_now(:second), -365 * 86_400, :second)

    dates =
      Enum.map(activities || [], fn a -> a.source_created_at end) ++
        Enum.map(repos || [], fn r -> r.pushed_at end)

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

  defp profile_readme?(_, _), do: false

  defp recent?(nil, _now, _days), do: false

  defp recent?(%DateTime{} = at, %DateTime{} = now, days) do
    DateTime.compare(at, DateTime.add(now, -days * 86_400, :second)) != :lt
  end

  defp recent?(_, _, _), do: false

  defp meaningful_description?(desc) when is_binary(desc) do
    text = String.trim(desc)
    String.length(text) >= 20 and length(String.split(text, ~r/\s+/, trim: true)) >= 3
  end

  defp meaningful_description?(_), do: false

  # A repository counts as documented work when it has a meaningful description
  # or at least one topic.
  defp substantive_repo?(r) do
    meaningful_description?(r.description) or (r.topics || []) != []
  end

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
end
