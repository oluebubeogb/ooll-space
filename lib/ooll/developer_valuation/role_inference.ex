defmodule Ooll.DeveloperValuation.RoleInference do
  @moduledoc """
  Suggests likely roles and a seniority band from public repository metadata:
  languages, topics and repository names/descriptions. It never reads or uses
  GitHub profile README files or README text.
  It suggests, it does not test skills.
  """

  @role_labels %{
    "software_engineer" => "Software engineer",
    "frontend_engineer" => "Frontend engineer",
    "backend_engineer" => "Backend engineer",
    "fullstack_engineer" => "Fullstack engineer",
    "mobile_engineer" => "Mobile engineer",
    "data_engineer" => "Data engineer",
    "ml_engineer" => "Machine learning engineer",
    "devops_engineer" => "DevOps / platform engineer",
    "product_designer" => "Product designer",
    "other" => "Other technical role"
  }

  @signals %{
    "backend_engineer" => %{
      languages: ~w(elixir go python java ruby php rust scala c#),
      topics:
        ~w(api rest graphql phoenix rails django flask express postgres postgresql mysql mongodb microservices grpc backend server),
      keywords: [
        "backend",
        "back-end",
        "api",
        "server",
        "microservice",
        "graphql",
        "phoenix",
        "rails",
        "django",
        "auth"
      ]
    },
    "frontend_engineer" => %{
      languages: ~w(javascript typescript html css scss sass vue svelte astro),
      topics:
        ~w(react vue angular svelte nextjs nuxt tailwind css frontend ui ux-design web-app),
      keywords: [
        "frontend",
        "front-end",
        "react",
        "vue",
        "svelte",
        "next.js",
        "tailwind",
        "web app",
        "dashboard",
        "landing page"
      ]
    },
    "mobile_engineer" => %{
      languages: ~w(swift kotlin dart objective-c),
      topics: ~w(android ios flutter react-native swiftui mobile expo),
      keywords: ["mobile", "android", "ios", "flutter", "swiftui", "react native", "app store"]
    },
    "data_engineer" => %{
      languages: ~w(python sql r scala java),
      topics:
        ~w(etl data-pipeline spark airflow kafka pandas bigquery data-engineering analytics warehouse dbt),
      keywords: [
        "data pipeline",
        "etl",
        "analytics",
        "warehouse",
        "airflow",
        "spark",
        "data engineering"
      ]
    },
    "ml_engineer" => %{
      languages: ~w(python r julia jupyter-notebook),
      topics:
        ~w(machine-learning deep-learning ml pytorch tensorflow llm nlp computer-vision ai artificial-intelligence data-science),
      keywords: [
        "machine learning",
        "deep learning",
        "neural",
        "llm",
        "pytorch",
        "tensorflow",
        "model training",
        "nlp",
        "computer vision"
      ]
    },
    "devops_engineer" => %{
      languages: ~w(hcl shell dockerfile nix yaml),
      topics:
        ~w(devops kubernetes terraform docker ci-cd ci cd infrastructure ansible aws gcp azure monitoring observability sre),
      keywords: [
        "devops",
        "kubernetes",
        "terraform",
        "infrastructure",
        "deployment",
        "docker",
        "ci/cd",
        "pipeline",
        "monitoring"
      ]
    },
    "product_designer" => %{
      languages: ~w(css html),
      topics: ~w(design ux ui figma design-system wireframe prototyping branding),
      keywords: ["design system", "figma", "prototype", "ux", "ui kit", "wireframe", "design"]
    }
  }

  # Signals used to explain a fullstack match. The fullstack score itself is
  # computed from the frontend and backend scores together.
  @fullstack_signal %{
    languages: ~w(elixir go python java ruby php rust scala c# javascript typescript html css scss sass vue svelte astro),
    topics:
      ~w(api rest graphql phoenix rails django flask express postgres postgresql mysql mongodb microservices grpc backend server react vue angular svelte nextjs nuxt tailwind css frontend ui ux-design web-app),
    keywords: [
      "fullstack",
      "full-stack",
      "full stack",
      "backend",
      "api",
      "frontend",
      "react",
      "next.js",
      "vue",
      "dashboard",
      "web app"
    ]
  }

  def role_labels, do: @role_labels

  @doc """
  `repos` are the eligible public repositories (forks, excluded repositories
  and the profile README repository are already removed by the caller).
  `activities` are stored GitHub activity rows.
  """
  def infer(repos, activities, professional \\ %{})

  def infer(repos, activities, professional) when is_list(repos) do
    lang_counts = frequency(repos, fn r -> r.language end)
    topic_counts = repos |> Enum.flat_map(fn r -> List.wrap(r.topics) end) |> Enum.frequencies()
    repo_texts = Enum.map(repos, &repo_text/1)

    frontend = score_role(@signals["frontend_engineer"], lang_counts, topic_counts, repo_texts)
    backend = score_role(@signals["backend_engineer"], lang_counts, topic_counts, repo_texts)

    # Fullstack needs both frontend and backend signals. It ranks above each
    # side when both are strong.
    fullstack =
      if frontend > 0 and backend > 0 do
        (frontend + backend) * 0.65
      else
        0.0
      end

    scored =
      (@signals
       |> Enum.map(fn {role, sig} ->
         {role, score_role(sig, lang_counts, topic_counts, repo_texts)}
       end)
       |> Kernel.++([{"fullstack_engineer", fullstack}]))
      |> Enum.filter(fn {_role, score} -> score > 0 end)
      |> Enum.sort_by(fn {role, score} -> {-score, role} end)

    total = scored |> Enum.map(fn {_role, score} -> score end) |> Enum.sum()

    roles =
      case scored do
        [] ->
          [
            %{
              "role" => "software_engineer",
              "label" => "Software engineer",
              "confidence" => 0.5,
              "reasons" => [
                "No strong role signal in repository metadata. Default role used."
              ]
            }
          ]

        _ ->
          scored
          |> Enum.take(3)
          |> Enum.map(fn {role, score} ->
            %{
              "role" => role,
              "label" => Map.get(@role_labels, role, role),
              "confidence" => Float.round(score / max(total, 1.0), 2),
              "reasons" => reasons(role, lang_counts, topic_counts)
            }
          end)
      end

    {seniority, seniority_reason} = seniority(repos, activities, professional)

    %{
      "roles" => roles,
      "seniority" => seniority,
      "seniority_reason" => seniority_reason
    }
  end

  def infer(_, _, _), do: %{"roles" => [], "seniority" => "mid", "seniority_reason" => nil}

  # ---------------------------------------------------------------- scoring

  defp score_role(sig, lang_counts, topic_counts, repo_texts) do
    lang_score =
      sig.languages
      |> Enum.filter(&Map.has_key?(lang_counts, &1))
      |> Enum.map(fn lang -> min(Map.get(lang_counts, lang, 0), 3) * 1.0 end)
      |> Enum.sum()

    topic_score =
      sig.topics
      |> Enum.filter(&Map.has_key?(topic_counts, &1))
      |> Enum.map(fn topic -> min(Map.get(topic_counts, topic, 0), 2) * 2.0 end)
      |> Enum.sum()

    keyword_score =
      repo_texts
      |> Enum.map(fn text ->
        sig.keywords
        |> Enum.count(fn k -> String.contains?(text, k) end)
        |> min(3)
      end)
      |> Enum.sum()

    lang_score + topic_score + keyword_score
  end

  defp reasons(role, lang_counts, topic_counts) do
    sig = if role == "fullstack_engineer", do: @fullstack_signal, else: Map.get(@signals, role, %{})

    langs =
      sig
      |> Map.get(:languages, [])
      |> Enum.filter(&Map.has_key?(lang_counts, &1))
      |> Enum.sort_by(fn l -> -Map.get(lang_counts, l, 0) end)
      |> Enum.take(2)
      |> Enum.map(fn l -> "#{l} in #{Map.get(lang_counts, l, 0)} repositor#{if Map.get(lang_counts, l, 0) == 1, do: "y", else: "ies"}" end)

    topics =
      sig
      |> Map.get(:topics, [])
      |> Enum.filter(&Map.has_key?(topic_counts, &1))
      |> Enum.sort_by(fn t -> -Map.get(topic_counts, t, 0) end)
      |> Enum.take(3)
      |> Enum.map(fn t -> "##{t}" end)

    (langs ++ topics)
    |> case do
      [] -> ["Repository name or description matches this role."]
      list -> list
    end
  end

  # ---------------------------------------------------------------- seniority

  defp seniority(repos, activities, professional) do
    years = professional["years_experience"]

    if is_integer(years) and years > 0 do
      band =
        cond do
          years <= 1 -> "junior"
          years <= 3 -> "mid"
          years <= 6 -> "senior"
          years <= 9 -> "staff"
          true -> "lead"
        end

      {band, "#{years} year(s) of experience supplied by the developer."}
    else
      n_repos = length(repos)
      n_releases = Enum.count(activities, fn a -> a.event_type == "release" end)
      cutoff = DateTime.add(DateTime.utc_now(:second), -365 * 86_400, :second)

      active_months =
        (Enum.map(activities, fn a -> a.source_created_at end) ++
           Enum.map(repos, fn r -> r.pushed_at end))
        |> Enum.filter(fn
          %DateTime{} = at -> DateTime.compare(at, cutoff) != :lt
          _ -> false
        end)
        |> Enum.map(fn at -> {at.year, at.month} end)
        |> Enum.uniq()
        |> length()

      forked = Enum.count(repos, fn r -> (r.forks_count || 0) > 0 end)

      langs =
        repos
        |> Enum.map(& &1.language)
        |> Enum.reject(&(&1 in [nil, ""]))
        |> Enum.uniq()
        |> length()

      score =
        points(n_repos, [1, 3, 6, 12]) +
          points(n_releases, [1, 3, 6]) +
          points(active_months, [3, 6, 9]) +
          points(forked, [1, 3]) +
          points(langs, [3, 5])

      band =
        cond do
          score <= 1 -> "junior"
          score <= 4 -> "mid"
          score <= 8 -> "senior"
          score <= 11 -> "staff"
          true -> "lead"
        end

      reason =
        "Repository evidence score #{score}/14: #{n_repos} public repositor#{if n_repos == 1, do: "y", else: "ies"}, " <>
          "#{n_releases} release(s), #{active_months} active month(s) in the last year."

      {band, reason}
    end
  end

  defp points(value, thresholds) when is_integer(value) do
    Enum.count(thresholds, fn t -> value >= t end)
  end

  defp points(_, _), do: 0

  defp frequency(list, fun) do
    list
    |> Enum.map(fun)
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.frequencies()
  end

  defp repo_text(repo) do
    [repo.name, repo.description]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" ")
    |> String.downcase()
  end
end
