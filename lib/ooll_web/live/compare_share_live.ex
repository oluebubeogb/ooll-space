defmodule OollWeb.CompareShareLive do
  @moduledoc """
  Public page for a shared developer comparison snapshot. The link shows the
  saved result and its date for everyone. It never recalculates live.
  Private recruiter notes are never shown here.
  """
  use OollWeb, :live_view

  alias Ooll.DeveloperValuation.Compare
  alias OollWeb.CompareTable

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    {:ok,
     socket
     |> assign(page_title: "Shared developer comparison", found: false, result: nil, snapshot: nil, usernames: [])
     |> load(token)}
  end

  defp load(socket, token) do
    case Compare.get_shared(token) do
      {:ok, comparison} ->
        data = comparison.comparison_json || %{}

        assign(socket,
          found: true,
          result: data,
          snapshot: CompareTable.snapshot_label(data),
          usernames: comparison.usernames || []
        )

      _ ->
        assign(socket, found: false, result: nil, snapshot: nil, usernames: [])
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
              <.hlabel icon="layers" tag="h1" class="disc-title">Shared developer comparison</.hlabel>
              <p class="t-sm muted" style="margin-top:2px">
                @{Enum.join(@usernames, ", @")}
                <span :if={@snapshot}>· {@snapshot}</span>
              </p>
              <p class="t-xs muted" style="margin-top:2px">
                This is a saved snapshot. Everyone who opens this link sees the same result and date. It does not recalculate live.
              </p>
            </div>
            <span class="tag tag-live">saved snapshot</span>
          </div>

          <CompareTable.table result={@result} />

          <section :if={(@result["failed"] || []) != []} class="card disc-panel val-section">
            <div class="rail-head"><.hlabel icon="info">Not evaluated</.hlabel></div>
            <ul class="val-list" style="margin-top:8px">
              <li :for={f <- @result["failed"]}>@{f["username"]}: {f["error"]}</li>
            </ul>
          </section>

          <p class="t-xs muted" style="margin-top:8px">
            Recruiter notes are private to their owner and are never shown on a shared link.
            Scores are decision support only, not an automated hiring decision.
          </p>
        <% else %>
          <section class="card disc-panel" style="margin-top:14px">
            <.hlabel icon="lock">This comparison link is not available</.hlabel>
            <p class="t-sm fg2" style="margin-top:8px">
              The link is invalid, or the owner deleted this comparison.
            </p>
          </section>
        <% end %>
      </div>
    </Layouts.app>
    """
  end
end
