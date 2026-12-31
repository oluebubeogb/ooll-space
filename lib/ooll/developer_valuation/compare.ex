defmodule Ooll.DeveloperValuation.Compare do
  @moduledoc """
  Side-by-side comparison of 2 to 5 developers. Each developer is evaluated
  from public evidence only (fresh GitHub fetch when available, stored data
  otherwise). Results are saved as a snapshot for the requesting user.
  Recruiter notes are private to their owner.
  """
  import Ecto.Query

  alias Ooll.DeveloperValuation
  alias Ooll.DeveloperValuation.{Comparison, Entitlements, RecruiterNote}
  alias Ooll.GitHub.Policy
  alias Ooll.Repo

  @roles [{"backend", "Backend roles"}, {"frontend", "Frontend roles"}, {"platform", "Platform / DevOps roles"}, {"general", "General software engineering"}]

  def parse_usernames(value) when is_binary(value) do
    value
    |> String.split(~r/[\s,;]+/, trim: true)
    |> Enum.map(&DeveloperValuation.normalize_username/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
    |> validate_count()
  end

  def parse_usernames(value) when is_list(value) do
    value
    |> Enum.map(&DeveloperValuation.normalize_username/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
    |> validate_count()
  end

  def parse_usernames(_), do: {:error, :need_two}

  defp validate_count(list) do
    cond do
      length(list) < 2 -> {:error, :need_two}
      length(list) > 5 -> {:error, :too_many}
      Enum.any?(list, fn u -> not DeveloperValuation.valid_username?(u) end) -> {:error, :invalid_username}
      true -> {:ok, list}
    end
  end

  @doc "Builds the comparison map for 2 to 5 usernames. Premium only."
  def build(user, raw_usernames, params \\ %{}) when is_map(params) do
    with true <- Entitlements.premium?(user) || {:error, :premium_required},
         {:ok, usernames} <- parse_usernames(raw_usernames) do
      results = Enum.map(usernames, fn username -> {username, DeveloperValuation.evaluate_username(username, params)} end)
      rows = for {username, {:ok, res}} <- results, do: row(username, res)

      failed =
        for {username, {:error, reason}} <- results do
          %{"username" => username, "error" => error_text(reason)}
        end

      if rows == [] do
        {:error, :no_candidates}
      else
        comparison = %{
          "generated_at" => DateTime.to_iso8601(DateTime.utc_now(:second)),
          "params" => %{
            "region" => to_string(params["region"] || params[:region] || "worldwide"),
            "currency" => to_string(params["currency"] || params[:currency] || "USD")
          },
          "developers" => rows,
          "failed" => failed,
          "summary" => comparative_summary(rows),
          "role_fit" => role_fit_summary(rows),
          "note" =>
            "Side-by-side comparison of independent public-evidence assessments. Scores are decision support only, not an automated hiring decision."
        }

        {:ok, comparison}
      end
    end
  end

  def save(user, usernames, params, comparison) do
    %Comparison{}
    |> Comparison.changeset(%{
      owner_user_id: user.id,
      usernames: usernames,
      params: params,
      comparison_json: comparison,
      status: "done",
      share_token: new_share_token()
    })
    |> Repo.insert()
  end

  defp new_share_token do
    :crypto.strong_rand_bytes(18) |> Base.url_encode64(padding: false)
  end

  @doc """
  Public lookup by share token. Returns the saved snapshot as it was taken.
  It never recalculates. Deleting the comparison stops the link.
  """
  def get_shared(token) when is_binary(token) and byte_size(token) > 0 do
    case Repo.get_by(Comparison, share_token: token) do
      %Comparison{} = comparison -> {:ok, comparison}
      _ -> {:error, :not_found}
    end
  end

  def get_shared(_), do: {:error, :not_found}

  def list_comparisons(user, limit \\ 10) do
    Repo.all(
      from c in Comparison,
        where: c.owner_user_id == ^user.id,
        order_by: [desc: c.inserted_at, desc: c.id],
        limit: ^limit
    )
  end

  def delete_comparison(user, id) do
    case get_comparison(user, id) do
      {:ok, comparison} -> Repo.delete(comparison)
      _ -> {:error, :not_found}
    end
  end

  def get_comparison(user, id) when is_binary(id) do
    case Integer.parse(id) do
      {n, _} -> get_comparison(user, n)
      _ -> {:error, :not_found}
    end
  end

  def get_comparison(user, id) when is_integer(id) do
    case Repo.get(Comparison, id) do
      %Comparison{owner_user_id: owner_id} = comparison when owner_id == user.id ->
        {:ok, comparison}

      _ ->
        {:error, :not_found}
    end
  end

  def get_comparison(_user, _id), do: {:error, :not_found}

  def notes_for(user, usernames) when is_list(usernames) do
    Repo.all(
      from n in RecruiterNote,
        where: n.owner_user_id == ^user.id and n.username in ^usernames
    )
    |> Map.new(fn n -> {n.username, n.note} end)
  end

  def notes_for(_user, _), do: %{}

  def save_note(user, username, note) do
    username = DeveloperValuation.normalize_username(username)
    text = note |> to_string() |> Policy.sanitize(2000) |> String.trim()

    cond do
      not DeveloperValuation.valid_username?(username) ->
        {:error, :invalid_username}

      text == "" ->
        case Repo.get_by(RecruiterNote, owner_user_id: user.id, username: username) do
          nil -> {:ok, nil}
          existing -> Repo.delete(existing)
        end

      true ->
        existing =
          Repo.get_by(RecruiterNote, owner_user_id: user.id, username: username) ||
            %RecruiterNote{owner_user_id: user.id, username: username}

        existing
        |> RecruiterNote.changeset(%{owner_user_id: user.id, username: username, note: text})
        |> Repo.insert_or_update()
    end
  end

  # ---------------------------------------------------------------- rows

  defp row(username, %{report: report}) do
    r = structured(report)
    comps = get_in(r, ["competency_scores", "competencies"]) || []

    %{
      "username" => username,
      "name" => get_in(r, ["developer_overview", "name"]),
      "profile_url" => get_in(r, ["developer_overview", "profile_url"]),
      "seniority" => get_in(r, ["seniority_assessment", "classification"]),
      "overall_score" => get_in(r, ["competency_scores", "technical_score"]),
      "competencies" =>
        Enum.map(comps, fn c ->
          %{
            "key" => c["key"],
            "label" => c["label"],
            "weight" => c["weight"],
            "score" => c["score"],
            "confidence" => c["confidence"],
            "evidence" => c["evidence"] || []
          }
        end),
      "strengths" => r["technical_strengths"] || [],
      "gaps" => r["gaps_risks"] || [],
      "salary" =>
        (r["estimated_salary"] || %{})
        |> Map.take(["available", "min", "max", "currency", "period", "range_text"]),
      "ownership" => %{
        "own_ratio" => get_in(r, ["portfolio_ownership", "own_ratio"]),
        "original_work_percent" => get_in(r, ["portfolio_ownership", "original_work_percent"]),
        "original_count" => get_in(r, ["portfolio_ownership", "original_count"]),
        "fork_count" => get_in(r, ["portfolio_ownership", "fork_count"]),
        "merged_pr_count" => get_in(r, ["portfolio_ownership", "merged_pr_count"])
      },
      "consistency" => %{
        "score" => get_in(r, ["consistency_analysis", "category", "score"]),
        "note" => "Activity in active months over a 12-month window."
      },
      "role_fit" => role_fit(comps),
      "live" => get_in(r, ["evidence_methodology", "live", "live"]) == true
    }
  end

  # evaluate_username returns the built report map itself, while a stored
  # report row holds the map in "structured_report". Accept both shapes.
  defp structured(%{structured_report: report}) when is_map(report), do: report
  defp structured(report) when is_map(report), do: report
  defp structured(_), do: %{}

  defp role_fit(comps) do
    score = fn key -> comps |> Enum.find(fn c -> c["key"] == key end) |> case do
      %{"score" => s} when is_integer(s) -> s
      _ -> nil
    end end

    avg = fn keys ->
      values = keys |> Enum.map(score) |> Enum.reject(&is_nil/1)
      if values == [], do: nil, else: round(Enum.sum(values) / length(values))
    end

    %{
      "backend" => avg.(["backend_api", "database_engineering", "security_testing_reliability"]),
      "frontend" => avg.(["frontend_engineering", "problem_solving_product", "original_engineering_contributions"]),
      "platform" => avg.(["devops_infrastructure", "system_architecture", "security_testing_reliability"]),
      "general" => avg.(["original_engineering_contributions", "backend_api", "frontend_engineering", "problem_solving_product"])
    }
  end

  defp comparative_summary(rows) do
    ranked =
      rows
      |> Enum.filter(fn r -> is_integer(r["overall_score"]) end)
      |> Enum.sort_by(fn r -> -r["overall_score"] end)

    top =
      case ranked do
        [h | _] -> "#{h["username"]} has the highest overall technical score (#{h["overall_score"]}/100)."
        _ -> "No developer has a complete technical score yet."
      end

    ownership =
      rows
      |> Enum.filter(fn r -> is_number(get_in(r, ["ownership", "original_work_percent"])) end)
      |> Enum.sort_by(fn r -> -get_in(r, ["ownership", "original_work_percent"]) end)

    ownership_text =
      case ownership do
        [h | _] ->
          "#{h["username"]} has the highest original work share (#{get_in(h, ["ownership", "original_work_percent"])}%)."

        _ ->
          nil
      end

    lowest =
      case Enum.reverse(ranked) do
        [l | _] -> "Lowest scored: #{l["username"]} (#{l["overall_score"]}/100)."
        _ -> nil
      end

    [top, ownership_text, lowest]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
  end

  defp role_fit_summary(rows) do
    parts =
      @roles
      |> Enum.map(fn {key, label} ->
        top = role_fit_top(rows, key)
        if top == "", do: nil, else: "#{label}: #{top}"
      end)
      |> Enum.reject(&is_nil/1)

    case parts do
      [] -> "Role fit is not available for these developers yet."
      _ -> Enum.join(parts, ". ") <> "."
    end
  end

  defp role_fit_top(rows, key) do
    rows
    |> Enum.map(fn r -> {r["username"], get_in(r, ["role_fit", key])} end)
    |> Enum.filter(fn {_u, s} -> is_integer(s) end)
    |> Enum.sort_by(fn {_u, s} -> -s end)
    |> Enum.take(2)
    |> Enum.map(fn {u, s} -> "#{u} (#{s})" end)
    |> Enum.join(", ")
  end

  defp error_text(:not_found), do: "GitHub account not found."
  defp error_text(:no_profile), do: "No public GitHub data found for this username."
  defp error_text(:invalid_username), do: "Invalid GitHub username."
  defp error_text(:disabled), do: "Developer valuation is turned off."
  defp error_text(_), do: "Could not evaluate this username."
end
