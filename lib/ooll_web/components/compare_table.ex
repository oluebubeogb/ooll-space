defmodule OollWeb.CompareTable do
  @moduledoc """
  Frozen side-by-side comparison table. Used by the owner compare page and by
  public snapshot links, so both show the same rows and the same snapshot date.
  """
  use OollWeb, :html

  alias Ooll.DeveloperValuation.Intel

  attr :result, :map, required: true

  def table(assigns) do
    rows = assigns.result["developers"] || []
    assigns = assign(assigns, rows: rows, snapshot: snapshot_label(assigns.result))

    ~H"""
    <section class="card disc-panel val-section">
      <div class="rail-head">
        <.hlabel icon="chart">Side-by-side comparison</.hlabel>
        <span class="mono t-xs muted">{@result["params"]["region"]} · {@result["params"]["currency"]} · monthly</span>
      </div>
      <p :if={@snapshot} class="t-xs muted" style="margin-top:6px">
        Snapshot taken {@snapshot}. This result is frozen and does not change.
      </p>
      <p class="t-sm fg2" style="margin-top:8px">{@result["summary"]}</p>
      <p class="t-sm" style="margin-top:4px">{@result["role_fit"]}</p>
      <div class="table-wrap" style="margin-top:10px">
        <table class="table disc-table">
          <thead>
            <tr>
              <th>Signal</th>
              <th :for={row <- @rows}>@{row["username"]}</th>
            </tr>
          </thead>
          <tbody>
            <tr>
              <td class="semi t-sm">Seniority</td>
              <td :for={row <- @rows} class="t-sm">{row["seniority"] || "Not available"}</td>
            </tr>
            <tr>
              <td class="semi t-sm">Overall technical score</td>
              <td :for={row <- @rows} class="mono t-sm">
                {if is_integer(row["overall_score"]), do: "#{row["overall_score"]}/100", else: "Not available"}
              </td>
            </tr>
            <tr>
              <td class="semi t-sm">Salary range (monthly)</td>
              <td :for={row <- @rows} class="mono t-xs">
                {if get_in(row, ["salary", "available"]) == true,
                  do: row["salary"]["range_text"],
                  else: "Not available"}
              </td>
            </tr>
            <tr>
              <td class="semi t-sm">Original work share</td>
              <td :for={row <- @rows} class="mono t-xs">
                {get_in(row, ["ownership", "original_work_percent"]) || 0}%
              </td>
            </tr>
            <tr>
              <td class="semi t-sm">Original repos / forks / merged PRs</td>
              <td :for={row <- @rows} class="mono t-xs">
                {get_in(row, ["ownership", "original_count"]) || 0} / {get_in(row, ["ownership", "fork_count"]) || 0} / {get_in(row, ["ownership", "merged_pr_count"]) || 0}
              </td>
            </tr>
            <tr>
              <td class="semi t-sm">Activity consistency</td>
              <td :for={row <- @rows} class="mono t-xs">
                {if is_integer(get_in(row, ["consistency", "score"])),
                  do: "#{get_in(row, ["consistency", "score"])}/100",
                  else: "Not available"}
              </td>
            </tr>
            <tr>
              <td class="semi t-sm">Role fit: backend</td>
              <td :for={row <- @rows} class="mono t-xs">{fit_cell(row, "backend")}</td>
            </tr>
            <tr>
              <td class="semi t-sm">Role fit: frontend</td>
              <td :for={row <- @rows} class="mono t-xs">{fit_cell(row, "frontend")}</td>
            </tr>
            <tr>
              <td class="semi t-sm">Role fit: platform / DevOps</td>
              <td :for={row <- @rows} class="mono t-xs">{fit_cell(row, "platform")}</td>
            </tr>
            <tr>
              <td class="semi t-sm">Role fit: general software</td>
              <td :for={row <- @rows} class="mono t-xs">{fit_cell(row, "general")}</td>
            </tr>
            <tr :for={i <- 0..7}>
              <td class="semi t-sm">{comp_label(@result, i)}</td>
              <td :for={row <- @rows} class="mono t-xs">{comp_cell(row, i)}</td>
            </tr>
          </tbody>
        </table>
      </div>
      <p class="t-xs muted" style="margin-top:8px">{@result["note"]}</p>
    </section>
    """
  end

  @doc "Snapshot date in GMT+1, or nil when the result has no date."
  def snapshot_label(result) when is_map(result) do
    with ts when is_binary(ts) <- result["generated_at"],
         {:ok, dt, _} <- DateTime.from_iso8601(ts) do
      gmt1(dt, "%d %b %Y %H:%M") <> " GMT+1"
    else
      _ -> nil
    end
  end

  def snapshot_label(_), do: nil

  defp fit_cell(row, key) do
    case get_in(row, ["role_fit", key]) do
      score when is_integer(score) -> "#{score}/100"
      _ -> "—"
    end
  end

  defp comp_label(result, index) do
    first = List.first(result["developers"] || []) || %{}

    case Enum.at(first["competencies"] || [], index) do
      %{"label" => label} -> label
      _ -> (Enum.at(Intel.competencies(), index) || %{})["label"] || "Competency #{index + 1}"
    end
  end

  defp comp_cell(row, index) do
    case Enum.at(row["competencies"] || [], index) do
      %{"score" => score, "confidence" => confidence} when is_integer(score) ->
        "#{score}/100 · #{confidence}"

      _ ->
        "Insufficient public evidence"
    end
  end
end
