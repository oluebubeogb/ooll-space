defmodule OollWeb.ValuationShareLive do
  @moduledoc """
  Public page for a shared Premium valuation report. Access is only by the raw
  share token; the owner can revoke it, and it stops working on expiry or when
  the owner's Premium ends. Revoked, expired and unknown links all show the
  same not-found state.
  """
  use OollWeb, :live_view

  alias Ooll.DeveloperValuation
  alias OollWeb.{ValuationFullReport, ValuationReport}

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    {:ok,
     socket
     |> assign(page_title: "Shared developer valuation", found: false, report: %{}, owner: nil, valuation: nil, accepted_at: nil)
     |> load(token)}
  end

  defp load(socket, token) do
    case DeveloperValuation.shared_report(token) do
      {:ok, %{report: report, owner: owner, valuation: valuation}} ->
        assign(socket,
          found: true,
          report: report.structured_report,
          owner: owner,
          valuation: valuation,
          accepted_at: report.accepted_at
        )

      _ ->
        assign(socket, found: false, report: %{}, owner: nil, valuation: nil, accepted_at: nil)
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} shell={:page}>
      <div class="val-wrap">
        <%= if @found do %>
          <div class="row between" style="flex-wrap:wrap;gap:10px">
            <div>
              <.hlabel icon="chart" tag="h1" class="disc-title">Shared developer valuation</.hlabel>
              <p class="t-sm muted" style="margin-top:2px">
                Shared by @{@owner.username} · Developer Market Estimate · methodology v{@report["methodology_version"]}
              </p>
              <p :if={@accepted_at} class="t-xs" style="margin-top:2px">
                Accepted by the developer on {Calendar.strftime(@accepted_at, "%d %b %Y")}. It is still decision support only, not a salary offer.
              </p>
              <p :if={!@accepted_at} class="t-xs muted" style="margin-top:2px">
                This is an independent assessment. The developer has not accepted this report. It is decision support only.
              </p>
            </div>
            <span class="tag tag-live">owner-shared link</span>
          </div>

          <ValuationReport.summary r={@report} />
          <ValuationFullReport.report r={@report} />
          <ValuationReport.technical_evidence r={@report} />
          <ValuationReport.portfolio_review r={@report} />
          <ValuationReport.market_comparison r={@report} />
          <ValuationReport.growth_plan r={@report} />
          <ValuationReport.history rows={@report["valuation_history"] || []} />

          <section class="card disc-panel val-section">
            <div class="rail-head">
              <.hlabel icon="list">Limitations</.hlabel>
            </div>
            <ul class="val-list">
              <li :for={l <- @report["limitations"]}>{l}</li>
            </ul>
            <p class="t-xs muted" style="margin-top:8px">
              Shared by the owner for this link only. The owner can revoke the link at any time, and it expires after 30 days.
            </p>
          </section>
        <% else %>
          <section class="card disc-panel" style="margin-top:14px">
            <.hlabel icon="lock">This report link is not available</.hlabel>
            <p class="t-sm fg2" style="margin-top:8px">
              The link is invalid, expired or revoked. Ask the developer for a new link.
            </p>
          </section>
        <% end %>
      </div>
    </Layouts.app>
    """
  end
end
