defmodule OollWeb.ValuationReport do
  @moduledoc "Shared display components for the Developer Valuation summary and report sections."
  use Phoenix.Component

  import OollWeb.Icons
  import OollWeb.Format
  import OollWeb.UI

  alias Ooll.DeveloperValuation

  attr :r, :map, required: true

  def summary(assigns) do
    ~H"""
    <div :if={@r["status"] == "not_enough_data"} class="disc-alert" style="margin-bottom:12px">
      <.ico name="info" class="icon-14" /> Not enough data. No public repository or activity evidence is stored yet. Add repositories or sync the profile, or add professional context.
    </div>

    <div class="val-hero">
      <div class="val-hero-main">
        <.hlabel icon="wallet">Market compensation estimate</.hlabel>
        <%= if @r["compensation"]["available"] do %>
          <div class="val-range">
            {short_money(@r["compensation"]["min"])}–{short_money(@r["compensation"]["max"])}
            <span class="val-cur">{@r["compensation"]["currency"]}</span>
          </div>
          <div class="t-sm muted">
            {String.capitalize(@r["compensation"]["basis"])} per month · {@r["compensation"]["engagement_type"]} · median
            {short_money(@r["compensation"]["median"])} {@r["compensation"]["currency"]}
          </div>
        <% else %>
          <div class="val-withheld">
            <b>Compensation range not available</b>
            <p class="t-sm muted">{@r["compensation"]["reason"]}</p>
          </div>
        <% end %>
      </div>
      <div class="val-hero-side">
        <div class="val-metric">
          <div class="n">{@r["evidence_index"] || "—"}<span class="t-sm muted">/100</span></div>
          <div class="l">Evidence profile</div>
        </div>
        <div class="val-metric">
          <div class="n" style="text-transform:capitalize">{@r["confidence"]}</div>
          <div class="l">Confidence</div>
        </div>
      </div>
    </div>
    <p class="t-xs muted" style="margin-top:8px">{@r["confidence_reason"]}</p>
    <div
      :if={suggested_roles(@r) != []}
      class="row gap6 wrap"
      style="margin-top:8px;align-items:center"
    >
      <span class="t-xs muted">Likely roles from repositories:</span>
      <span :for={role <- suggested_roles(@r)} class="chip">
        {role["label"]} · {round((role["confidence"] || 0) * 100)}%
      </span>
    </div>
    <p :if={suggested_seniority(@r)} class="t-xs muted" style="margin-top:4px">
      Suggested seniority: {suggested_seniority(@r)}. {get_in(@r, ["suggested", "seniority_reason"])}
    </p>
    """

  end

  attr :r, :map, required: true

  def technical_evidence(assigns) do
    r = assigns.r

    assigns =
      assign(assigns,
        categories:
          (r["portfolio_review"] || %{})
          |> Map.get("categories", %{})
          |> Enum.sort_by(fn {_k, c} -> -(c["weight"] || 0.0) end),
        languages:
          (r["technical_evidence_map"] || %{})
          |> Map.get("languages", %{})
          |> Enum.sort_by(fn {_k, count} -> -count end),
        topics:
          (r["technical_evidence_map"] || %{})
          |> Map.get("topics", %{})
          |> Enum.take(12),
        repos: (r["technical_evidence_map"] || %{}) |> Map.get("repositories", [])
      )

    ~H"""
    <section class="card disc-panel val-section">
      <div class="rail-head">
        <.hlabel icon="layers">Technical evidence map</.hlabel>
        <span class="tag">rubric, not a skill test</span>
      </div>
      <p class="t-sm muted">Observable portfolio evidence, scored by category. Every signal links to its source or is marked user-supplied.</p>

      <div class="val-cats">
        <div :for={{_key, c} <- @categories} class="val-cat">
          <div class="row between">
            <span class="semi t-sm">{c["label"]}</span><span class="mono t-sm">{c["score"]}/100</span>
          </div>
          <div class="val-bar"><span style={"width:#{c["score"]}%"}></span></div>
          <div class="t-xs muted">{c["note"]}</div>
        </div>
      </div>

      <div class="val-cols">
        <div>
          <.hlabel icon="code">Languages</.hlabel>
          <div class="row gap6 wrap" style="margin-top:6px">
            <span :for={{lang, count} <- @languages} class="chip">{lang} · {count}</span>
            <span :if={@languages == []} class="t-sm muted">No languages stored.</span>
          </div>
          <p class="t-xs muted" style="margin-top:6px">Shows use, not proficiency.</p>
        </div>
        <div>
          <.hlabel icon="tag">Topics and tools</.hlabel>
          <div class="row gap6 wrap" style="margin-top:6px">
            <span :for={{topic, count} <- @topics} class="chip">#{topic} · {count}</span>
            <span :if={@topics == []} class="t-sm muted">No topics stored.</span>
          </div>
        </div>
      </div>

      <div class="val-cols">
        <div>
          <.hlabel icon="info">Not included</.hlabel>
          <ul class="val-list">
            <li :for={m <- @r["portfolio_review"]["missing"]}>{m}</li>
          </ul>
        </div>
        <div>
          <.hlabel icon="package">Source repositories</.hlabel>
          <ul class="val-list">
            <li :for={repo <- Enum.take(@repos, 6)}>
              <a href={repo["url"]} target="_blank" rel="noopener noreferrer" class="semi">
                {repo["full_name"] || repo["name"]}
              </a>
              <span :if={repo["language"]} class="muted"> · {repo["language"]}</span>
            </li>
            <li :if={@repos == []} class="muted">No public repositories stored.</li>
          </ul>
        </div>
      </div>
    </section>
    """
  end

  attr :r, :map, required: true

  def market_comparison(assigns) do
    ~H"""
    <section class="card disc-panel val-section">
      <div class="rail-head">
        <.hlabel icon="chart">Market comparison</.hlabel>
        <span :if={@r["market_comparison"]["benchmark"]} class="tag tag-live">dated benchmark</span>
        <span :if={!@r["market_comparison"]["benchmark"]} class="tag tag-early">not available</span>
      </div>
      <%= if b = @r["market_comparison"]["benchmark"] do %>
        <div class="val-bench">
          <div><div class="l">Role cohort</div><div class="semi">{opt_label("roles", b["role_family"])} · {opt_label("seniorities", b["seniority"])}</div></div>
          <div><div class="l">Geography</div><div class="semi">{opt_label("regions", b["geography"])} · {b["currency"]} · {b["basis"]} · {b["engagement_type"]}</div></div>
          <div><div class="l">Range</div><div class="semi">{num(b["min_amount"])}–{num(b["max_amount"])} · median {num(b["median_amount"])}</div></div>
          <div><div class="l">Source</div><div class="semi">{b["source_name"]}</div><div class="t-xs muted">Collected {fmt_date(b["collected_at"])} · sample {num(b["sample_size"])}</div></div>
        </div>
        <p class="t-sm fg2" style="margin-top:8px">{@r["market_comparison"]["positioning"]}</p>
        <p :if={b["methodology"] not in [nil, ""]} class="t-xs muted" style="margin-top:6px">
          Methodology: {b["methodology"]}
        </p>
        <p :if={b["source_url"] not in [nil, ""]} class="t-xs" style="margin-top:6px">
          <a href={b["source_url"]} target="_blank" rel="noopener noreferrer">Open benchmark source</a>
        </p>
      <% else %>
        <div class="val-withheld">
          <b>No market reference data for this cohort</b>
          <p class="t-sm muted">
            Ooll does not invent a compensation range when reference data for the selected role, seniority, region, currency, basis and engagement type is missing.
          </p>
        </div>
      <% end %>
      <p class="t-xs muted" style="margin-top:8px">{@r["market_comparison"]["note"]}</p>
    </section>
    """
  end

  attr :r, :map, required: true

  def portfolio_review(assigns) do
    ~H"""
    <section class="card disc-panel val-section">
      <div class="rail-head">
        <.hlabel icon="package">Portfolio review</.hlabel>
        <span class="mono t-xs muted">{length(@r["portfolio_review"]["repositories"])} shown</span>
      </div>
      <div class="proj-list" style="padding:0;gap:8px;margin-top:8px">
        <article :for={repo <- @r["portfolio_review"]["repositories"]} class="card mini-proj" style="box-shadow:none">
          <div class="row between">
            <a class="semi" href={repo["url"]} target="_blank" rel="noopener noreferrer">{repo["full_name"] || repo["name"]}</a>
            <span :if={repo["language"]} class="tag">{repo["language"]}</span>
          </div>
          <p :if={repo["description"]} class="t-sm fg2 mt4 clamp-2">{repo["description"]}</p>
          <div class="t-xs muted" style="margin-top:6px">
            <span :if={repo["pushed_at"]}>last push {fmt_date(repo["pushed_at"])}</span>
            <span :if={repo["topics"] != []}> · {Enum.map_join(Enum.take(repo["topics"], 4), " ", &"##{&1}")}</span>
          </div>
        </article>
        <p :if={@r["portfolio_review"]["repositories"] == []} class="empty">No public repositories stored.</p>
      </div>
      <p class="t-xs muted" style="margin-top:8px">{@r["portfolio_review"]["note"]}</p>
    </section>
    """
  end

  attr :r, :map, required: true

  def growth_plan(assigns) do
    ~H"""
    <section class="card disc-panel val-section">
      <div class="rail-head">
        <.hlabel icon="rocket">Growth plan</.hlabel>
        <span class="tag">90 days</span>
      </div>
      <div class="val-cols">
        <div>
          <.hlabel icon="check">Strengths</.hlabel>
          <ul class="val-list">
            <li :for={s <- @r["strengths_gaps"]["strengths"]}>{s}</li>
            <li :if={@r["strengths_gaps"]["strengths"] == []} class="muted">No category is at 65 or above yet.</li>
          </ul>
        </div>
        <div>
          <.hlabel icon="target">Gaps</.hlabel>
          <ul class="val-list">
            <li :for={g <- @r["strengths_gaps"]["gaps"]}>{g}</li>
            <li :if={@r["strengths_gaps"]["gaps"] == []} class="muted">No evidence gaps found by the rubric.</li>
          </ul>
        </div>
      </div>
      <div class="val-plan">
        <div :for={phase <- @r["improvement_plan"]} class="val-phase">
          <span class="tag tag-feat">{phase["window"]}</span>
          <ul class="val-list">
            <li :for={action <- phase["actions"]}>{action}</li>
          </ul>
        </div>
      </div>
    </section>
    """
  end

  attr :rows, :list, required: true
  attr :can_delete, :boolean, default: false

  def history(assigns) do
    ~H"""
    <section class="card disc-panel val-section">
      <div class="rail-head">
        <.hlabel icon="history">Valuation history</.hlabel>
        <span class="mono t-xs muted">{length(@rows)} snapshot(s)</span>
      </div>
      <div class="table-wrap">
        <table class="table disc-table">
          <thead>
            <tr><th>Date</th><th>Scenario</th><th>Index</th><th>Confidence</th><th>Range</th><th>Method</th><th>What changed</th><th :if={@can_delete}></th></tr>
          </thead>
          <tbody>
            <tr :for={h <- @rows}>
              <td class="mono t-xs">{fmt_date(h["generated_at"])}</td>
              <td class="t-xs">{opt_label("roles", h["selected_role"])} · {h["seniority"]} · {h["region"]} · {h["engagement_type"]}</td>
              <td class="mono">{h["evidence_index"] || "—"}</td>
              <td style="text-transform:capitalize">{h["confidence"]}</td>
              <td class="mono t-xs">
                {if h["compensation_min"] && h["compensation_max"], do: "#{num(h["compensation_min"])}–#{num(h["compensation_max"])} #{h["currency"]}", else: "not available"}
              </td>
              <td class="mono t-xs">v{h["methodology_version"]}</td>
              <td class="t-xs muted">{h["changes"] || "—"}</td>
              <td :if={@can_delete}>
                <button
                  type="button"
                  class="btn btn-ghost"
                  style="height:26px;padding:0 8px"
                  phx-click="delete_history_row"
                  phx-value-id={h["id"]}
                  data-confirm="Delete this valuation snapshot?"
                  aria-label="Delete snapshot"
                  title="Delete snapshot"
                >
                  <.ico name="trash" class="icon-14" />
                </button>
              </td>
            </tr>
          </tbody>
        </table>
        <p :if={@rows == []} class="empty">No snapshots yet.</p>
      </div>
    </section>
    """
  end

  defp opt_label(kind, value), do: DeveloperValuation.label(kind, value)

  defp suggested_roles(r) do
    case get_in(r, ["suggested", "roles"]) do
      list when is_list(list) -> list
      _ -> []
    end
  end

  defp suggested_seniority(r) do
    case get_in(r, ["suggested", "seniority"]) do
      nil -> nil
      "" -> nil
      key -> DeveloperValuation.label("seniorities", key)
    end
  end

  defp fmt_date(nil), do: "—"
  defp fmt_date(%DateTime{} = d), do: Calendar.strftime(d, "%d %b %Y")

  defp fmt_date(s) when is_binary(s) do
    case DateTime.from_iso8601(s) do
      {:ok, dt, _} -> Calendar.strftime(dt, "%d %b %Y")
      _ -> s
    end
  end
end
