defmodule OollWeb.ValuationFullReport do
  @moduledoc "Renders the full Developer Valuation report in the standard 9-section order."
  use Phoenix.Component

  import OollWeb.Format
  import OollWeb.UI

  attr :r, :map, required: true

  def report(assigns) do
    assigns =
      assign(assigns,
        comps: get_in(assigns.r, ["competency_scores", "competencies"]) || [],
        ownership: assigns.r["portfolio_ownership"] || %{},
        overview: assigns.r["developer_overview"] || %{},
        seniority: assigns.r["seniority_assessment"] || %{},
        salary: assigns.r["estimated_salary"] || %{},
        hiring: assigns.r["hiring_recommendation"] || %{},
        methodology: assigns.r["evidence_methodology"] || %{},
        live: get_in(assigns.r, ["evidence_methodology", "live"]) || assigns.r["live_data"] || %{}
      )

    ~H"""
    <%= if @overview != %{} do %>
      <section class="card disc-panel val-section">
        <div class="rail-head">
          <.hlabel icon="user">1. Developer overview</.hlabel>
          <span :if={@overview["live"] == true} class="tag tag-live">fresh GitHub data</span>
          <span :if={@overview["live"] != true} class="tag tag-early">stored data</span>
        </div>
        <p class="t-sm fg2" style="margin-top:8px">{@overview["summary"]}</p>
        <div class="val-snap" style="margin-top:8px">
          <div>
            <div class="l">Developer</div>
            <div class="semi">
              {@overview["name"] || "Not provided"}
              <span class="muted">· @{@overview["login"]}</span>
            </div>
          </div>
          <div>
            <div class="l">Selected role</div>
            <div class="semi">{opt_label("roles", @overview["role"])}</div>
          </div>
          <div>
            <div class="l">Overall technical score</div>
            <div class="semi">{@overview["technical_score"] || "Not available"}/100</div>
          </div>
          <div>
            <div class="l">Original work share</div>
            <div class="semi">{@overview["original_work_percent"] || 0}%</div>
          </div>
          <div>
            <div class="l">Public repositories</div>
            <div class="semi">{@overview["public_repositories"] || 0}</div>
          </div>
          <div>
            <div class="l">Data freshness</div>
            <div class="semi">
              {if @overview["live"] == true,
                do: "Fetched " <> date_text(@overview["fetched_at"]),
                else: "Stored metadata (live fetch not available)"}
            </div>
          </div>
        </div>
      </section>

      <section class="card disc-panel val-section">
        <div class="rail-head">
          <.hlabel icon="layers">2. GitHub portfolio &amp; ownership analysis</.hlabel>
          <span class="mono t-xs muted">{@ownership["original_work_percent"] || 0}% original work</span>
        </div>
        <p class="t-sm fg2" style="margin-top:8px">{@ownership["summary"]}</p>
        <div class="val-snap" style="margin-top:8px">
          <div><div class="l">Original repos</div><div class="semi">{@ownership["original_count"] || 0}</div></div>
          <div><div class="l">Forks with own changes</div><div class="semi">{@ownership["fork_delta_count"] || 0} of {@ownership["fork_count"] || 0}</div></div>
          <div><div class="l">Merged pull requests</div><div class="semi">{@ownership["merged_pr_count"] || 0}</div></div>
          <div><div class="l">Docs-only repos</div><div class="semi">{@ownership["docs_only_count"] || 0}</div></div>
        </div>
        <div class="table-wrap" style="margin-top:10px">
          <table class="table disc-table">
            <thead>
              <tr><th>Repository or project</th><th>Type</th><th>Credit</th><th>Evidence</th></tr>
            </thead>
            <tbody>
              <tr :for={c <- Enum.take(@ownership["contributions"] || [], 12)}>
                <td class="t-xs">
                  <a :if={c["url"]} href={c["url"]} target="_blank" rel="noopener noreferrer" class="semi">{c["repo"]}</a>
                  <span :if={!c["url"]} class="semi">{c["repo"]}</span>
                </td>
                <td class="t-xs mono">{type_label(c["type"])}</td>
                <td class="t-xs mono">{c["credit"]}</td>
                <td class="t-sm">{c["evidence"]}</td>
              </tr>
            </tbody>
          </table>
          <p :if={(@ownership["contributions"] || []) == []} class="empty">No contributions stored.</p>
        </div>
        <p class="t-xs muted" style="margin-top:8px">{@ownership["note"]}</p>
      </section>

      <section class="card disc-panel val-section">
        <div class="rail-head">
          <.hlabel icon="chart">3. Technical competency scores</.hlabel>
          <span class="tag">fixed weights</span>
        </div>
        <p class="t-sm muted" style="margin-top:8px">
          Overall technical score: <b>{get_in(@r, ["competency_scores", "technical_score"]) || "Not available"}/100</b>.
        </p>
        <div class="table-wrap" style="margin-top:8px">
          <table class="table disc-table">
            <thead>
              <tr><th>Competency</th><th>Weight</th><th>Score</th><th>Confidence</th><th>Evidence</th></tr>
            </thead>
            <tbody>
              <tr :for={c <- @comps}>
                <td class="t-sm semi">{c["label"]}</td>
                <td class="mono t-xs">{weight_percent(c["weight"])}</td>
                <td class="mono t-xs">
                  {if is_integer(c["score"]), do: "#{c["score"]}/100", else: "Insufficient public evidence"}
                </td>
                <td class="t-xs" style="text-transform:capitalize">{c["confidence"]}</td>
                <td class="t-xs">
                  <ul class="val-list">
                    <li :for={e <- c["evidence"] || []}>{e}</li>
                  </ul>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>

      <section class="card disc-panel val-section">
        <div class="rail-head"><.hlabel icon="check">4. Technical strengths</.hlabel></div>
        <ul class="val-list" style="margin-top:8px">
          <li :for={s <- @r["technical_strengths"] || []}>{s}</li>
          <li :if={(@r["technical_strengths"] || []) == []} class="muted">No strength signal reached the threshold yet.</li>
        </ul>
      </section>

      <section class="card disc-panel val-section">
        <div class="rail-head"><.hlabel icon="target">5. Gaps / risks</.hlabel></div>
        <ul class="val-list" style="margin-top:8px">
          <li :for={g <- @r["gaps_risks"] || []}>{g}</li>
          <li :if={(@r["gaps_risks"] || []) == []} class="muted">No gap was found by the rubric.</li>
        </ul>
      </section>

      <section class="card disc-panel val-section">
        <div class="rail-head">
          <.hlabel icon="user">6. Seniority classification</.hlabel>
          <span class="tag tag-live">{@seniority["classification"] || "Not available"}</span>
        </div>
        <p class="t-sm fg2" style="margin-top:8px">{@seniority["justification"]}</p>
        <ul class="val-list" style="margin-top:8px">
          <li :for={f <- @seniority["factors"] || []}>{f}</li>
        </ul>
      </section>

      <section class="card disc-panel val-section">
        <div class="rail-head">
          <.hlabel icon="wallet">7. Estimated market salary</.hlabel>
          <span class="tag" :if={@salary["available"] == true}>single range</span>
          <span class="tag tag-early" :if={@salary["available"] != true}>not available</span>
        </div>
        <div :if={@salary["available"] == true} class="val-salary">
          <div class="val-salary-col">
            <div class="l">{(@salary["heading"] || "Estimated monthly salary")}</div>
          </div>
          <div class="val-salary-money">
            <span class="val-range">{short_money(@salary["min"])}</span>
            <span class="val-salary-div"></span>
            <span class="val-range">{short_money(@salary["max"])}</span>
            <span class="val-cur">{@salary["currency"]}</span>
          </div>
          <div class="val-salary-col right">
            <div class="l">{@salary["context_line"]}</div>
          </div>
        </div>
        <p :if={@salary["available"] != true} class="t-sm muted" style="margin-top:8px">
          {(@salary["heading"] || "Estimated monthly salary")}
        </p>
        <p :if={@salary["available"] != true} class="t-sm muted">{@salary["context_line"]}</p>
        <p :if={@salary["available"] != true} class="t-sm fg2">
          No market reference range is available for this cohort. Ooll does not invent a salary.
        </p>
        <ul class="val-list" style="margin-top:8px">
          <li :for={d <- @salary["drivers"] || []}>{d}</li>
        </ul>
        <p class="t-xs muted" style="margin-top:6px">{get_in(@salary, ["expectation_impact", "note"])}</p>
      </section>

      <section class="card disc-panel val-section">
        <div class="rail-head">
          <.hlabel icon="flag">8. Hiring recommendation &amp; interview questions</.hlabel>
        </div>
        <div class="semi" style="margin-top:8px">{@hiring["recommendation"] || "Not available"}</div>
        <p class="t-sm fg2" style="margin-top:4px">{@hiring["summary"]}</p>
        <p :if={@hiring["next_step"] not in [nil, ""]} class="t-sm muted">{@hiring["next_step"]}</p>
        <ol class="val-list" style="margin-top:8px;padding-left:18px">
          <li :for={q <- @hiring["interview_questions"] || []}>{q}</li>
        </ol>
        <p class="t-xs muted" style="margin-top:6px">{@hiring["note"]}</p>
      </section>

      <section class="card disc-panel val-section">
        <div class="rail-head">
          <.hlabel icon="list">9. Evidence confidence &amp; methodology notes</.hlabel>
          <span class="tag">v{@r["methodology_version"]}</span>
        </div>
        <div class="val-snap" style="margin-top:8px">
          <div>
            <div class="l">Confidence</div>
            <div class="semi" style="text-transform:capitalize">{@methodology["confidence"] || @r["confidence"]}</div>
          </div>
          <div>
            <div class="l">Benchmark source</div>
            <div class="semi t-xs">{@methodology["benchmark_source"]}</div>
          </div>
          <div>
            <div class="l">Data</div>
            <div class="semi t-xs">{@live["note"] || "Live data status not stored."}</div>
          </div>
        </div>
        <p class="t-sm muted" style="margin-top:8px">{@methodology["confidence_reason"] || @r["confidence_reason"]}</p>
        <ul class="val-list" style="margin-top:8px">
          <li :for={g <- @methodology["guardrails"] || []}>{g}</li>
          <li :for={n <- @methodology["notes"] || []}>{n}</li>
        </ul>
        <p class="t-xs muted" style="margin-top:8px">Limitations</p>
        <ul class="val-list">
          <li :for={l <- @r["limitations"] || []}>{l}</li>
        </ul>
      </section>
    <% else %>
      <section class="card disc-panel val-section">
        <div class="rail-head"><.hlabel icon="info">Report sections not built yet</.hlabel></div>
        <p class="t-sm fg2" style="margin-top:8px">
          This snapshot was generated with an older method. Select "Recalculate" or "Refresh estimate" to build the ordered report sections.
        </p>
      </section>
    <% end %>
    """
  end

  defp opt_label(kind, value), do: Ooll.DeveloperValuation.label(kind, value)

  defp weight_percent(w) when is_number(w), do: "#{round(w * 100)}%"
  defp weight_percent(_), do: "0%"

  defp type_label("original"), do: "original"
  defp type_label("docs"), do: "docs only"
  defp type_label("fork_delta"), do: "fork delta"
  defp type_label("fork"), do: "fork (no own changes)"
  defp type_label("merged_pr"), do: "merged PR"
  defp type_label(other), do: to_string(other)

  defp date_text(nil), do: "unknown date"

  defp date_text(iso) when is_binary(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, dt, _} -> Calendar.strftime(dt, "%d %b %Y")
      _ -> iso
    end
  end

  defp date_text(other), do: to_string(other)
end
