defmodule OollWeb.AdminValuationLive do
  @moduledoc """
  Admin: Developer Valuation. Manage dated market benchmarks (add, approve,
  reject) and review recent valuation snapshots. Benchmarks without a source,
  collection date or approval status are never used by the engine.
  """
  use OollWeb, :live_view

  import Ecto.Query

  alias Ooll.DeveloperValuation
  alias Ooll.DeveloperValuation.{Benchmark, Benchmarks, Entitlements, Featured, Feedback, Valuation}

  @impl true
  def mount(_params, _session, socket) do
    {:ok, socket |> assign(page_title: "Valuation admin") |> load()}
  end

  defp load(socket) do
    assign(socket,
      benchmarks: Benchmarks.list(100),
      options: DeveloperValuation.options(),
      statuses: Benchmark.statuses(),
      rows: recent_valuations(),
      feedbacks: recent_feedbacks(),
      featured: Featured.list(),
      paywall_enabled: Entitlements.paywall_enabled?(),
      total_valuations: Ooll.Repo.aggregate(Valuation, :count),
      approved_count:
        Ooll.Repo.aggregate(from(b in Benchmark, where: b.quality_status == "approved"), :count)
    )
  end

  defp recent_valuations do
    Ooll.Repo.all(
      from v in Valuation,
        order_by: [desc: v.generated_at, desc: v.id],
        limit: 50,
        preload: [:user]
    )
  end

  defp recent_feedbacks do
    Ooll.Repo.all(
      from f in Feedback,
        order_by: [desc: f.inserted_at, desc: f.id],
        limit: 50,
        preload: [:user]
    )
  end

  @impl true
  def handle_event("add_benchmark", %{"benchmark" => b}, socket) do
    case Benchmarks.create(benchmark_attrs(b)) do
      {:ok, _benchmark} ->
        {:noreply, socket |> load() |> put_flash(:info, "Benchmark added.")}

      {:error, %Ecto.Changeset{} = cs} ->
        {:noreply, put_flash(socket, :error, changeset_error(cs))}
    end
  end

  def handle_event("status", %{"id" => id, "status" => status}, socket) do
    case Benchmarks.get(id) do
      nil ->
        {:noreply, put_flash(socket, :error, "Benchmark not found.")}

      benchmark ->
        case Benchmarks.set_status(benchmark, status) do
          {:ok, _} -> {:noreply, socket |> load() |> put_flash(:info, "Benchmark updated.")}
          {:error, _} -> {:noreply, put_flash(socket, :error, "Could not update the benchmark.")}
        end
    end
  end

  def handle_event("feedback_status", %{"id" => id, "status" => status}, socket)
      when status in ~w(open reviewed rejected) do
    with {n, _} <- Integer.parse(to_string(id)),
         %Feedback{} = fb <- Ooll.Repo.get(Feedback, n) do
      reviewed = if status == "open", do: nil, else: DateTime.utc_now(:second)

      case fb |> Ecto.Changeset.change(status: status, reviewed_at: reviewed) |> Ooll.Repo.update() do
        {:ok, _} -> {:noreply, socket |> load() |> put_flash(:info, "Feedback updated.")}
        {:error, _} -> {:noreply, put_flash(socket, :error, "Could not update the feedback.")}
      end
    else
      _ -> {:noreply, put_flash(socket, :error, "Feedback not found.")}
    end
  end

  def handle_event("feature", %{"featured" => f}, socket) do
    attrs = %{"note" => f["note"] || "", "rank" => int_or_nil(f["rank"]) || 0}
    user = socket.assigns.current_scope.user

    case Featured.feature(f["login"], attrs, user) do
      {:ok, _} ->
        {:noreply, socket |> load() |> put_flash(:info, "Featured list updated.")}

      {:error, :invalid_login} ->
        {:noreply, put_flash(socket, :error, "Enter a valid GitHub username or profile URL.")}

      {:error, :not_found} ->
        {:noreply, put_flash(socket, :error, "That GitHub profile was not found.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not feature that developer.")}
    end
  end

  def handle_event("unfeature", %{"id" => id}, socket) do
    case Integer.parse(to_string(id)) do
      {n, ""} ->
        Featured.remove(n)
        {:noreply, socket |> load() |> put_flash(:info, "Removed from featured.")}

      _ ->
        {:noreply, put_flash(socket, :error, "That featured developer was not found.")}
    end
  end

  def handle_event("toggle_paywall", _params, socket) do
    enabled = not Entitlements.paywall_enabled?()

    case Entitlements.set_paywall(enabled) do
      {:ok, _} ->
        message =
          if enabled,
            do: "Free/Premium split is on. Free users see the summary only until you grant Premium.",
            else: "Free/Premium split is off. All users now see the full report."

        {:noreply, socket |> load() |> put_flash(:info, message)}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not change the access mode.")}
    end
  end

  defp benchmark_attrs(b) do
    %{
      "role_family" => b["role_family"],
      "seniority" => b["seniority"],
      "geography" => b["geography"],
      "currency" => b["currency"] |> to_string() |> String.trim() |> String.upcase(),
      "engagement_type" => b["engagement_type"],
      "basis" => b["basis"],
      "min_amount" => int_or_nil(b["min_amount"]),
      "max_amount" => int_or_nil(b["max_amount"]),
      "median_amount" => int_or_nil(b["median_amount"]),
      "source_name" => b["source_name"],
      "source_url" => b["source_url"],
      "sample_size" => int_or_nil(b["sample_size"]),
      "collected_at" => parse_date(b["collected_at"]),
      "methodology" => b["methodology"],
      "quality_status" => b["quality_status"]
    }
  end

  defp int_or_nil(value) do
    case Integer.parse(to_string(value || "")) do
      {n, _} -> n
      _ -> nil
    end
  end

  defp parse_date(value) do
    case Date.from_iso8601(to_string(value || "")) do
      {:ok, date} -> DateTime.new!(date, ~T[00:00:00], "Etc/UTC")
      _ -> nil
    end
  end

  defp changeset_error(%Ecto.Changeset{errors: errors}) do
    errors
    |> Enum.map(fn {field, {msg, _opts}} -> "#{field} #{msg}" end)
    |> Enum.join("; ")
  end

  defp status_tag("approved"), do: "tag tag-live"
  defp status_tag("pending"), do: "tag tag-feat"
  defp status_tag(_), do: "tag tag-trend"

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} active="admin" shell={:page}>
      <div class="disc-wrap">
        <div class="row between" style="flex-wrap:wrap;gap:10px">
          <div>
            <.link navigate={~p"/admin"} class="t-xs muted row gap6" style="align-items:center">
              <.ico name="back" class="icon-12" /> Admin
            </.link>
            <.hlabel icon="chart" tag="h1" class="disc-title">Developer valuation</.hlabel>
            <p class="t-sm muted" style="margin-top:2px">
              Dated market benchmarks and recent valuation snapshots. Approved database benchmarks override the built-in 2025 market reference table, which derives a range when no database benchmark exists.
            </p>
          </div>
          <div class="row gap6" style="flex-wrap:wrap;align-items:center">
            <span class="tag">snapshots {num(@total_valuations)}</span>
            <span class="tag tag-live">approved benchmarks {num(@approved_count)}</span>
          </div>
        </div>

        <section class="card disc-panel" style="margin-top:14px">
          <div class="rail-head">
            <.hlabel icon="lock">Access mode</.hlabel>
            <span class={["tag", !@paywall_enabled && "tag-live"]}>
              {if @paywall_enabled, do: "Free / Premium split on", else: "Everyone gets full access"}
            </span>
          </div>
          <p class="t-sm fg2" style="margin-top:6px">
            {if @paywall_enabled,
              do: "The split is on. Users see the full report only while their Premium period is active. Turn it off to show everything to every user again.",
              else: "Every user currently sees the full report, comparisons, history and sharing. Turn the split on to limit free users to the summary until you grant them Premium."}
          </p>
          <div class="row gap6" style="margin-top:10px;flex-wrap:wrap;align-items:center">
            <button
              type="button"
              class="btn btn-soft"
              phx-click="toggle_paywall"
              phx-disable-with="Saving…"
            >
              <.ico name="lock" class="icon-14" />
              {if @paywall_enabled, do: "Turn off split (everyone Premium)", else: "Turn on Free / Premium split"}
            </button>
            <span class="t-xs muted">
              Grant or extend one user's Premium from Admin → Users.
            </span>
          </div>
        </section>

        <section class="card disc-panel" style="margin-top:14px">
          <div class="rail-head">
            <.hlabel icon="star">Featured valuations</.hlabel>
            <span class="mono t-xs muted">{length(@featured)} shown on /valuation</span>
          </div>
          <p class="t-sm fg2" style="margin-top:6px">
            Pick developers for the featured list on the public Valuation page. Enter a plain GitHub username or profile URL. An unknown login is imported first when discovery is on.
          </p>
          <form id="feature-form" phx-submit="feature" class="val-form">
            <div class="val-grid">
              <div class="field">
                <label for="f-login">GitHub username</label>
                <input
                  id="f-login"
                  name="featured[login]"
                  type="text"
                  placeholder="octocat"
                  autocomplete="off"
                />
              </div>
              <div class="field">
                <label for="f-note">Short note (optional)</label>
                <input
                  id="f-note"
                  name="featured[note]"
                  type="text"
                  maxlength="140"
                  placeholder="Why this developer is featured"
                />
              </div>
              <div class="field">
                <label for="f-rank">Rank (lower shows first)</label>
                <input id="f-rank" name="featured[rank]" type="number" value="0" />
              </div>
            </div>
            <div class="row gap8" style="margin-top:4px">
              <button type="submit" class="btn btn-primary" phx-disable-with="Saving…">
                <.ico name="star" class="icon-14" /> Feature developer
              </button>
            </div>
          </form>
          <div :if={@featured != []} class="table-wrap" style="margin-top:10px">
            <table class="table disc-table">
              <thead>
                <tr><th>Rank</th><th>Developer</th><th>Note</th><th></th></tr>
              </thead>
              <tbody>
                <tr :for={f <- @featured} id={"featured-#{f.id}"}>
                  <td class="mono t-xs">{f.rank}</td>
                  <td class="semi t-sm">@{f.profile.login}</td>
                  <td class="t-xs">{f.note}</td>
                  <td>
                    <button
                      type="button"
                      class="btn btn-ghost"
                      style="height:26px"
                      phx-click="unfeature"
                      phx-value-id={f.id}
                    >remove</button>
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
          <p :if={@featured == []} class="t-sm muted" style="margin-top:10px">
            No featured developers yet.
          </p>
        </section>

        <section class="card disc-panel" style="margin-top:14px">
          <div class="rail-head">
            <.hlabel icon="plus">Add a market benchmark</.hlabel>
            <span class="tag">dated, sourced, approved</span>
          </div>
          <form id="benchmark-form" phx-submit="add_benchmark" class="val-form">
            <div class="val-grid">
              <div class="field">
                <label for="b-role">Role family</label>
                <select id="b-role" name="benchmark[role_family]">
                  <option :for={{label, value} <- @options["roles"]} value={value}>
                    {label}
                  </option>
                </select>
              </div>
              <div class="field">
                <label for="b-seniority">Seniority</label>
                <select id="b-seniority" name="benchmark[seniority]">
                  <option :for={{label, value} <- @options["seniorities"]} value={value}>
                    {label}
                  </option>
                </select>
              </div>
              <div class="field">
                <label for="b-region">Geography</label>
                <select id="b-region" name="benchmark[geography]">
                  <option :for={{label, value} <- @options["regions"]} value={value}>
                    {label}
                  </option>
                </select>
              </div>
              <div class="field">
                <label for="b-currency">Currency</label>
                <select id="b-currency" name="benchmark[currency]">
                  <option :for={{label, value} <- @options["currencies"]} value={value}>
                    {label}
                  </option>
                </select>
              </div>
              <div class="field">
                <label for="b-engagement">Engagement type</label>
                <select id="b-engagement" name="benchmark[engagement_type]">
                  <option :for={{label, value} <- @options["engagements"]} value={value}>
                    {label}
                  </option>
                </select>
              </div>
              <div class="field">
                <label for="b-basis">Basis</label>
                <select id="b-basis" name="benchmark[basis]">
                  <option :for={{label, value} <- @options["bases"]} value={value}>
                    {label}
                  </option>
                </select>
              </div>
              <div class="field">
                <label for="b-min">Minimum (monthly)</label>
                <input id="b-min" type="number" min="0" name="benchmark[min_amount]" placeholder="e.g. 400000" />
              </div>
              <div class="field">
                <label for="b-max">Maximum (monthly)</label>
                <input id="b-max" type="number" min="0" name="benchmark[max_amount]" placeholder="e.g. 900000" />
              </div>
              <div class="field">
                <label for="b-median">Median (monthly)</label>
                <input id="b-median" type="number" min="0" name="benchmark[median_amount]" placeholder="optional" />
              </div>
              <div class="field">
                <label for="b-sample">Sample size</label>
                <input id="b-sample" type="number" min="0" name="benchmark[sample_size]" placeholder="e.g. 120" />
              </div>
              <div class="field">
                <label for="b-date">Collected on</label>
                <input id="b-date" type="date" name="benchmark[collected_at]" />
              </div>
              <div class="field">
                <label for="b-status">Quality status</label>
                <select id="b-status" name="benchmark[quality_status]">
                  <option value="pending">Pending review</option>
                  <option value="approved">Approved</option>
                  <option value="rejected">Rejected</option>
                </select>
              </div>
              <div class="field">
                <label for="b-source">Source name</label>
                <input
                  id="b-source"
                  type="text"
                  name="benchmark[source_name]"
                  placeholder="Survey or dataset name"
                />
              </div>
              <div class="field">
                <label for="b-url">Source URL</label>
                <input
                  id="b-url"
                  type="url"
                  name="benchmark[source_url]"
                  placeholder="https://…"
                />
              </div>
            </div>
            <div class="field">
              <label for="b-method">Methodology</label>
              <textarea
                id="b-method"
                name="benchmark[methodology]"
                rows="2"
                placeholder="How the sample was collected, the period and the caveats"
              ></textarea>
            </div>
            <button type="submit" class="btn btn-primary" phx-disable-with="Saving…">
              <.ico name="plus" class="icon-14" /> Add benchmark
            </button>
            <p class="t-xs muted" style="margin-top:8px">
              Benchmarks older than 18 months are stale and are never used. A benchmark without a collection date or source fails validation.
            </p>
          </form>
        </section>

        <section class="card disc-panel" style="margin-top:12px">
          <div class="rail-head">
            <.hlabel icon="table">Market benchmarks</.hlabel>
            <span class="mono t-xs muted">{length(@benchmarks)}</span>
          </div>
          <div class="table-wrap">
            <table class="table disc-table">
              <thead>
                <tr>
                  <th>Cohort</th><th>Range (monthly)</th><th>Source</th><th>Collected</th><th>Sample</th><th>Status</th><th></th>
                </tr>
              </thead>
              <tbody>
                <tr :for={b <- @benchmarks}>
                  <td class="t-xs">
                    <span class="semi">{DeveloperValuation.label("roles", b.role_family)} · {DeveloperValuation.label("seniorities", b.seniority)}</span>
                    <div class="muted">
                      {DeveloperValuation.label("regions", b.geography)} · {b.currency} · {b.basis} · {b.engagement_type}
                    </div>
                  </td>
                  <td class="mono t-xs">
                    {if b.min_amount && b.max_amount, do: "#{num(b.min_amount)}–#{num(b.max_amount)}", else: "—"}
                    <div :if={b.median_amount} class="muted">median {num(b.median_amount)}</div>
                  </td>
                  <td class="t-xs">
                    <span>{b.source_name}</span>
                    <div :if={b.source_url not in [nil, ""]}>
                      <a href={b.source_url} target="_blank" rel="noopener noreferrer">source ↗</a>
                    </div>
                    <div :if={b.methodology not in [nil, ""]} class="muted clamp-2">{b.methodology}</div>
                  </td>
                  <td class="mono t-xs">
                    {Calendar.strftime(b.collected_at, "%d %b %Y")}
                    <div :if={!Benchmarks.fresh?(b)} class="tag tag-trend">stale</div>
                  </td>
                  <td class="mono t-xs">{b.sample_size || "—"}</td>
                  <td><span class={status_tag(b.quality_status)}>{b.quality_status}</span></td>
                  <td class="row gap6">
                    <button
                      type="button"
                      class="btn btn-soft"
                      style="height:26px"
                      phx-click="status"
                      phx-value-id={b.id}
                      phx-value-status="approved"
                    >approve</button>
                    <button
                      type="button"
                      class="btn btn-ghost"
                      style="height:26px"
                      phx-click="status"
                      phx-value-id={b.id}
                      phx-value-status="rejected"
                    >reject</button>
                  </td>
                </tr>
              </tbody>
            </table>
            <p :if={@benchmarks == []} class="empty">
              No benchmarks yet. Add a sourced, dated benchmark so the engine can show a range.
            </p>
          </div>
        </section>

        <section class="card disc-panel" style="margin-top:12px">
          <div class="rail-head">
            <.hlabel icon="flag">Corrections and appeals</.hlabel>
            <span class="mono t-xs muted">{length(@feedbacks)}</span>
          </div>
          <div class="table-wrap">
            <table class="table disc-table">
              <thead>
                <tr>
                  <th>Developer</th><th>Type</th><th>Message</th><th>Status</th><th>When</th><th></th>
                </tr>
              </thead>
              <tbody>
                <tr :for={f <- @feedbacks}>
                  <td class="semi t-sm">
                    {if f.user, do: "@" <> f.user.username, else: "deleted user"}
                  </td>
                  <td class="t-xs" style="text-transform:capitalize">{f.feedback_type}</td>
                  <td class="t-xs">{Map.get(f.correction_payload || %{}, "message")}</td>
                  <td><span class={status_tag(f.status)}>{f.status}</span></td>
                  <td class="mono t-xs">
                    {Calendar.strftime(f.inserted_at, "%d %b %Y %H:%M")}
                  </td>
                  <td class="row gap6">
                    <button
                      type="button"
                      class="btn btn-soft"
                      style="height:26px"
                      phx-click="feedback_status"
                      phx-value-id={f.id}
                      phx-value-status="reviewed"
                    >reviewed</button>
                    <button
                      type="button"
                      class="btn btn-ghost"
                      style="height:26px"
                      phx-click="feedback_status"
                      phx-value-id={f.id}
                      phx-value-status="rejected"
                    >reject</button>
                  </td>
                </tr>
              </tbody>
            </table>
            <p :if={@feedbacks == []} class="empty">
              No corrections or appeals yet.
            </p>
          </div>
        </section>

        <section class="card disc-panel" style="margin-top:12px">
          <div class="rail-head">
            <.hlabel icon="history">Recent valuations</.hlabel>
            <span class="mono t-xs muted">{length(@rows)} shown</span>
          </div>
          <div class="table-wrap">
            <table class="table disc-table">
              <thead>
                <tr>
                  <th>Developer</th><th>Scenario</th><th>Index</th><th>Confidence</th><th>Range</th><th>Method</th><th>State</th><th>When</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={v <- @rows}>
                  <td class="semi t-sm">
                    {if v.user, do: "@" <> v.user.username, else: "deleted user"}
                  </td>
                  <td class="t-xs">
                    {DeveloperValuation.label("roles", v.selected_role)} · {DeveloperValuation.label("seniorities", v.seniority)} · {DeveloperValuation.label("regions", v.region)} · {v.currency} · {v.engagement_type}
                  </td>
                  <td class="mono">{v.evidence_index || "—"}</td>
                  <td style="text-transform:capitalize">{v.confidence}</td>
                  <td class="mono t-xs">
                    {if v.compensation_min && v.compensation_max, do: "#{num(v.compensation_min)}–#{num(v.compensation_max)}", else: "withheld"}
                  </td>
                  <td class="mono t-xs">v{v.methodology_version}</td>
                  <td class="t-xs">
                    <span :if={v.status == "not_enough_data"} class="tag tag-early">not enough data</span>
                    <span :if={v.status == "ready"} class="tag tag-live">ready</span>
                    <span :if={v.visibility == "public_summary" && is_nil(v.hidden_at)} class="tag tag-feat">public summary</span>
                    <span :if={v.hidden_at} class="tag tag-trend">hidden</span>
                  </td>
                  <td class="mono t-xs">{ago(v.generated_at)}</td>
                </tr>
              </tbody>
            </table>
            <p :if={@rows == []} class="empty">No valuations yet.</p>
          </div>
        </section>
      </div>
    </Layouts.app>
    """
  end
end
