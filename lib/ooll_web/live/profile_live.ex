defmodule OollWeb.ProfileLive do
  @moduledoc "A person's profile: stats, input heatmap, built/contributing projects, inputs stream."
  use OollWeb, :live_view

  alias Ooll.{Accounts, Inputs, Projects, Feeds}
  alias Ooll.GitHub.Discovery
  alias OollWeb.LiveHooks

  @page 10

  @impl true
  def mount(%{"username" => username}, _session, socket) do
    viewer = LiveHooks.current_user(socket)

    case Accounts.get_user_by_username(username) do
      %Ooll.Accounts.User{} = user ->
        if user.banned_at && !(viewer && viewer.is_admin), do: raise(OollWeb.NotFound)
        mount_user(socket, user, viewer)

      nil ->
        case Discovery.get_public_profile(username) do
          nil -> raise OollWeb.NotFound
          profile -> mount_github(socket, profile)
        end
    end
  end

  defp mount_user(socket, user, viewer) do
    if connected?(socket) && viewer && viewer.id != user.id,
      do: Feeds.bump(viewer.id, "user", user.id, :view)

    built = Projects.projects_built_by(user)
    contributing = Projects.projects_contributing(user)

    {:ok,
     socket
     |> assign(
       user: user,
       gh: nil,
       me?: viewer && viewer.id == user.id,
       gh_owned: Discovery.claimed_profile_for_user(user.id),
       public_summary: Ooll.DeveloperValuation.public_summary(user.id),
       built: built,
       contributing: contributing,
       heat: heat_cells(Inputs.heatmap(user.id, 26)),
       page_title: "#{user.name} (@#{user.username})",
       offset: 0,
       more: true,
       report_open: false,
       meta: %{
         title: "#{user.name} on ooll.space",
         description: user.headline || user.bio || "#{user.name} builds in public on ooll.space",
         image: user.avatar_key && Ooll.Media.url(user.avatar_key, :avatar, 256),
         type: "profile"
       }
     )
     |> stream(:inputs, [])
     |> load()}
  end

  defp mount_github(socket, profile) do
    {:ok,
     socket
     |> assign(
       user: nil,
       gh: profile,
       me?: false,
       built: [],
       contributing: [],
       heat: nil,
       page_title: "#{profile.name || profile.login} (@#{profile.login})",
       offset: 0,
       more: false,
       report_open: false,
       meta: %{
         title: "#{profile.name || profile.login} on ooll.space",
         description: profile.bio || "GitHub-discovered developer profile on ooll.space",
         type: "profile"
       }
     )
     |> stream(:inputs, [])}
  end

  defp load(%{assigns: %{more: false}} = socket), do: socket

  defp load(socket) do
    viewer = LiveHooks.current_user(socket)
    a = socket.assigns
    fetched = Inputs.list_by_author(a.user.id, a.offset, viewer && viewer.id, @page + 1)
    inputs = Enum.take(fetched, @page)

    socket
    |> LiveHooks.track("input", Enum.map(inputs, & &1.id))
    |> stream(:inputs, inputs)
    |> assign(
      offset: a.offset + length(inputs),
      more: length(fetched) > @page,
      empty: a.offset == 0 and inputs == []
    )
  end

  # Pad to whole weeks (columns start on Sunday) and bucket counts into 5 levels.
  defp heat_cells(days) do
    {first, _} = hd(days)
    pad = rem(Date.day_of_week(first), 7)
    total = Enum.reduce(days, 0, fn {_, n}, acc -> acc + n end)
    cells = List.duplicate(nil, pad) ++ Enum.map(days, fn {d, n} -> {d, n, level(n)} end)
    %{cells: cells, total: total, weeks: div(length(cells) + 6, 7)}
  end

  defp level(0), do: 0
  defp level(1), do: 1
  defp level(2), do: 2
  defp level(n) when n <= 4, do: 3
  defp level(_), do: 4

  @impl true
  def handle_event("toggle-report", _, %{assigns: %{gh: gh}} = socket) when is_map(gh),
    do: {:noreply, update(socket, :report_open, &(!&1))}

  def handle_event("report", %{"report" => attrs}, %{assigns: %{gh: gh}} = socket)
      when is_map(gh) do
    user = LiveHooks.current_user(socket)

    if user && Ooll.RateLimit.check(:report, user.id) == :ok do
      Ooll.Moderation.report(
        user,
        Map.merge(attrs, %{"subject_type" => "github_profile", "subject_id" => gh.id})
      )
    end

    {:noreply,
     socket |> assign(report_open: false) |> put_flash(:info, "Thanks, an admin will review it.")}
  end

  def handle_event("load-more", _, %{assigns: %{gh: gh}} = socket) when is_map(gh),
    do: {:noreply, socket}

  def handle_event("load-more", _, socket), do: {:noreply, load(socket)}

  @impl true
  def handle_info(_, socket), do: {:noreply, socket}

  attr :p, :any, required: true

  defp mini_proj(assigns) do
    ~H"""
    <article class="card mini-proj" style="box-shadow:none">
      <div class="row between">
        <h3 style="display:flex;align-items:center;font-size:15px;font-weight:600">
          <.link navigate={~p"/p/#{@p.slug}"} class="stretch">{@p.title}</.link><.vb kind={
            project_badge(@p)
          } />
        </h3><.stage_tag stage={@p.stage} />
      </div>
      <p class="t-sm fg2 mt4 clamp-2">{@p.pitch}</p>
      <div :if={@p.genres != []} class="tagrow" style="margin-top:8px">
        <.genre_tags genres={@p.genres} limit={3} inferred={false} />
      </div>
      <div class="pstats" style="margin-top:8px">
        <b>{num(@p.inputs_count)}</b> inputs · <b>{num(@p.threads_count)}</b> threads
      </div>
    </article>
    """
  end

  @impl true
  def render(%{gh: %{} = _} = assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} shell={:two}>
      <section class="card profile-card">
        <div class="profile-head">
          <span class="av av-lg av-c0"><img src={@gh.avatar_url} alt="" /></span>
          <div class="grow" style="min-width:0">
            <h1 style="display:flex;align-items:center;font-size:16px;font-weight:600">
              {@gh.name || @gh.login}<.vb kind={github_badge(@gh)} />
            </h1>
            <div class="t-sm muted">
              @{@gh.login}{if @gh.location, do: " · #{@gh.location}"}
            </div>
            <div :if={@gh.claimed_by_user_id} class="row gap6 mt6" style="flex-wrap:wrap">
              <span class="tag tag-live">Claimed</span>
            </div>
          </div>
        </div>
        <p
          :if={@gh.bio not in [nil, ""]}
          class="post-body"
          style="padding:0 16px 12px"
        >
          {@gh.bio}
        </p>
        <div class="row gap8" style="padding:0 16px 12px;flex-wrap:wrap">
          <a
            class="btn btn-soft"
            href={@gh.html_url}
            target="_blank"
            rel="noopener noreferrer"
          ><.ico name="gh" class="icon-14" /> GitHub profile</a>
          <a
            :if={@gh.claimed_by}
            class="btn btn-soft"
            href={~p"/u/#{@gh.claimed_by.username}"}
          ><.ico name="user" class="icon-14" /> Ooll profile</a>
          <.link navigate={~p"/u/#{@gh.login}/valuation"} class="btn btn-soft">
            <.ico name="chart" class="icon-14" /> Valuation
          </.link>
        </div>
        <div class="profile-actions">
          <%= if is_nil(@gh.claimed_by_user_id) do %>
            <%= if @current_scope && @current_scope.user do %>
              <.link href={~p"/auth/github/claim/#{@gh.id}"} class="btn btn-primary btn-lg">
                <.ico name="gh" class="icon-14" /> Claim this profile
              </.link>
            <% else %>
              <.link navigate={~p"/users/log-in"} class="btn btn-primary btn-lg">
                <.ico name="gh" class="icon-14" /> Log in to claim
              </.link>
            <% end %>
          <% else %>
            <.link navigate={~p"/users/settings"} class="btn btn-ghost btn-lg">
              <.ico name="settings" class="icon-14" /> Manage profile
            </.link>
          <% end %>
        </div>
        <p class="t-xs muted" style="padding:0 16px 12px">
          Claiming confirms you control this GitHub account. It does not add the verified check. This profile uses public GitHub data only.
        </p>
        <div style="padding:0 16px 12px">
          <button type="button" class="btn btn-ghost" style="height:30px" phx-click="toggle-report">
            <.ico name="flag" class="icon-14" /> Report or request removal
          </button>
        </div>
        <div class="profile-stats">
          <div class="stat-box">
            <div class="n">{num(@gh.public_repos)}</div><div class="l">Public repos</div>
          </div>
          <div class="stat-box">
            <div class="n">{length(@gh.repositories)}</div><div class="l">Imported repos</div>
          </div>
        </div>
      </section>

      <section class="card" style="margin:12px 0">
        <div class="between row">
          <.hlabel icon="gh">Public repositories</.hlabel><span class="mono muted">{length(
            @gh.repositories
          )}</span>
        </div>
        <div class="proj-list" style="padding:0 14px;gap:10px">
          <article
            :for={r <- @gh.repositories}
            class="card mini-proj"
            style="box-shadow:none"
          >
            <div class="row between">
              <h3 style="font-size:15px;font-weight:600">
                <a
                  class="stretch"
                  href={r.html_url}
                  target="_blank"
                  rel="noopener noreferrer"
                >{r.name}</a>
              </h3><span :if={r.language} class="tag">{r.language}</span>
            </div>
            <p :if={r.description} class="t-sm fg2 mt4 clamp-2">{r.description}</p>
            <div class="pstats" style="margin-top:8px">
              ★ {num(r.stars_count)}<span :if={r.topics != []}> · {Enum.take(r.topics, 4) |> Enum.map_join(" ", &"##{&1}")}</span>
            </div>
          </article>
        </div>
        <p :if={@gh.repositories == []} class="empty">No public repositories imported yet.</p>
      </section>

      <div :if={@report_open} class="modal-root">
        <div class="modal-backdrop" phx-click="toggle-report"></div>
        <div class="modal" role="dialog" aria-modal="true">
          <div class="modal-head">
            <h2 class="h-label"><.ico name="flag" class="icon-14" /><span>Report this profile</span></h2>
          </div>
          <.form for={%{}} as={:report} phx-submit="report" class="fgrid">
            <select name="report[reason]" class="select">
              <option :for={r <- Ooll.Moderation.Report.reasons()} value={r}>
                {String.capitalize(r)}
              </option>
            </select>
            <textarea
              name="report[details]"
              class="textarea"
              rows="3"
              placeholder="This is my profile, or this profile is wrong (optional)"
            ></textarea>
            <div class="row gap8" style="justify-content:flex-end">
              <button type="button" class="btn btn-ghost" phx-click="toggle-report">Cancel</button><button class="btn btn-danger">Report</button>
            </div>
          </.form>
        </div>
      </div>
    </Layouts.app>
    """
  end

  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={@current_scope}
      nav={@nav}
      active={if @me?, do: "profile"}
    >
      <section class="card profile-card">
        <div class="profile-head">
          <.av user={@user} size="av-lg" />
          <div class="grow" style="min-width:0">
            <h1 style="display:flex;align-items:center;font-size:16px;font-weight:600">
              {@user.name}<.vb kind={user_badge(@user)} />
            </h1>
            <div class="t-sm muted">
              @{@user.username}{if @user.location, do: " · #{@user.location}"}{if @user.country,
                do: ", #{@user.country}"}
            </div>
            <div :if={@user.headline} class="t-sm fg2 mt4">{@user.headline}</div>
            <div class="row gap6 mt6" style="flex-wrap:wrap">
              <span :if={@user.is_investor} class="tag tag-open">investor</span>
              <span :if={@user.kind == "org"} class="tag tag-watch">organisation</span>
              <span :for={r <- @user.roles} class="chip">{r}</span>
            </div>
          </div>
        </div>
        <p
          :if={@user.bio not in [nil, "", @user.headline]}
          class="post-body"
          style="padding:0 16px 12px"
        >
          {linkify(@user.bio)}
        </p>
        <div :if={extra_skills(@user) != []} class="taglist tl-skills" style="padding:0 16px 12px">
          <span
            :for={{s, i} <- Enum.with_index(extra_skills(@user))}
            class={"tl c-#{Enum.at(~w(green terra ochre teal plum olive), rem(i, 6))}"}
          >{s}</span>
        </div>
        <div :if={@user.links != []} class="row gap8" style="padding:0 16px 12px;flex-wrap:wrap">
          <a
            :for={l <- @user.links}
            class="btn btn-soft ext"
            href={l["url"]}
            target="_blank"
            rel="noopener noreferrer"
          ><.ico name={if host(l["url"]) =~ "github", do: "gh", else: "link"} class="icon-14" /> {l[
            "label"
          ] || host(l["url"])}</a>
        </div>
        <div class="profile-actions">
          <%= if @me? do %>
            <.link navigate={~p"/users/settings"} class="btn btn-ghost btn-lg"><.ico
              name="edit"
              class="icon-14"
            /> Edit profile</.link>
            <.link
              :if={@gh_owned}
              navigate={~p"/developer-valuation"}
              class="btn btn-soft btn-lg"
            ><.ico name="chart" class="icon-14" /> Developer valuation</.link>
            <.link navigate={~p"/projects/new"} class="btn btn-primary btn-lg"><.ico
              name="plus"
              class="icon-14"
            /> New project</.link>
          <% else %>
            <.link navigate={~p"/u/#{@user.username}/valuation"} class="btn btn-soft btn-lg"><.ico
              name="chart"
              class="icon-14"
            /> Valuation</.link>
            <.link navigate={~p"/messages/to/#{@user.username}"} class="btn btn-primary btn-lg"><.ico
              name="message"
              class="icon-14"
            /> Message</.link>
            <.link
              :if={p = List.first(@built)}
              navigate={~p"/p/#{p.slug}?join=1"}
              class="btn btn-ghost btn-lg"
            ><.ico name="fork" class="icon-14" /> Collaborate</.link>
          <% end %>
        </div>
        <div class="profile-stats">
          <div class="stat-box">
            <div class="n">{num(@user.inputs_count)}</div><div class="l">Inputs</div>
          </div>
          <div class="stat-box">
            <div class="n">{num(@user.threads_count)}</div><div class="l">Threads</div>
          </div>
          <div class="stat-box">
            <div class="n">{length(@built) + length(@contributing)}</div><div class="l">Projects</div>
          </div>
        </div>
      </section>

      <section :if={@public_summary} class="card val-public-card" style="margin:12px 0">
        <div class="rail-head">
          <.hlabel icon="chart">Developer market estimate</.hlabel>
          <span class="tag">owner enabled</span>
        </div>
        <div class="val-public-grid">
          <div class="val-public-stat">
            <div class="n">{@public_summary["evidence_index"] || "—"}<span class="t-sm muted">/100</span></div>
            <div class="l">Evidence index</div>
          </div>
          <div class="val-public-stat">
            <div class="n" style="text-transform:capitalize">{@public_summary["confidence"]}</div>
            <div class="l">Confidence</div>
          </div>
          <div class="val-public-stat">
            <div class="n" style="font-size:14px">
              {Ooll.DeveloperValuation.label("roles", @public_summary["selected"]["role"])}
            </div>
            <div class="l">
              {Ooll.DeveloperValuation.label("seniorities", @public_summary["selected"]["seniority"])} ·
              {Ooll.DeveloperValuation.label("regions", @public_summary["selected"]["region"])}
            </div>
          </div>
        </div>
        <%= if @public_summary["compensation"]["available"] do %>
          <div class="val-band">
            <b>{num(@public_summary["compensation"]["min"])}–{num(@public_summary["compensation"]["max"])} {@public_summary["compensation"]["currency"]}</b>
            <span class="t-xs muted">
              {String.capitalize(@public_summary["selected"]["basis"])} ·
              {@public_summary["selected"]["engagement_type"]} · benchmark dated
              {Calendar.strftime(@public_summary["benchmark_as_of"], "%d %b %Y")}
            </span>
          </div>
        <% else %>
          <p class="t-sm muted" style="margin-top:8px">
            Compensation range withheld: no approved, dated benchmark for this cohort.
          </p>
        <% end %>
        <p class="t-xs muted" style="margin-top:8px">
          A scenario selected by the owner, estimated from public evidence and dated benchmarks. It is not a salary offer or a verified skill measure. Updated
          {Calendar.strftime(@public_summary["generated_at"], "%d %b %Y")}.
        </p>
      </section>

      <section class="card heatmap-wrap" style="margin:12px 0">
        <div class="between row">
          <.hlabel icon="activity">Inputs</.hlabel><span class="mono muted">{@heat.total} in 26 weeks</span>
        </div>
        <div class="heatmap" style={"grid-template-columns:repeat(#{@heat.weeks}, minmax(6px, 14px))"}>
          <%= for c <- @heat.cells do %>
            <%= if c do %>
              <% {d, n, l} = c %><span
                class={["heat", l > 0 && "h#{l}"]}
                title={"#{n} input#{if n != 1, do: "s"} · #{Calendar.strftime(d, "%d %b %Y")}"}
              ></span>
            <% else %>
              <span class="heat" style="visibility:hidden"></span>
            <% end %>
          <% end %>
        </div>
        <div class="heat-legend">
          Less
          <span class="heat"></span><span class="heat h1"></span><span class="heat h2"></span><span class="heat h3"></span><span class="heat h4"></span>
          More
        </div>
      </section>

      <section :if={@built != []} class="m-only" style="margin:0 0 12px">
        <div class="sortbar">
          <.hlabel icon="package">Built</.hlabel><span class="mono muted">{length(@built)}</span>
        </div>
        <div class="proj-list" style="padding:0 14px;gap:10px">
          <.mini_proj :for={p <- @built} p={p} />
        </div>
      </section>

      <div class="sortbar">
        <.hlabel icon="history">Inputs</.hlabel><span class="mono muted">{num(@user.inputs_count)}</span>
      </div>
      <div id="profile-inputs" class="feed" phx-update="stream" phx-viewport-bottom={@more && "load-more"}>
        <.input_card :for={{dom_id, i} <- @streams.inputs} input={i} id={dom_id} />
      </div>
      <.endless more={@more} empty={@empty} empty_text={"#{@user.name} hasn't posted an input yet."} />

      <:rail>
        <section class="card rail-card">
          <div class="rail-head">
            <.hlabel icon="package">Built</.hlabel><span class="mono muted">{length(@built)}</span>
          </div>
          <div class="proj-list" style="padding:0">
            <.mini_proj :for={p <- @built} p={p} />
            <p :if={@built == []} class="t-sm muted">No projects yet.</p>
          </div>
        </section>
        <section :if={@contributing != []} class="card rail-card">
          <div class="rail-head">
            <.hlabel icon="fork">Contributing to</.hlabel><span class="mono muted">{length(
              @contributing
            )}</span>
          </div>
          <div class="proj-list" style="padding:0">
            <.mini_proj :for={p <- @contributing} p={p} />
          </div>
        </section>
        <section class="card rail-card">
          <div class="rail-head">
            <.hlabel icon="share">Share</.hlabel>
          </div>
          <.share_row url={"#{base_url()}/u/#{@user.username}"} title={"#{@user.name} on ooll.space"} />
        </section>
      </:rail>
    </Layouts.app>
    """
  end

  defp extra_skills(user), do: (user.skills || []) -- (user.roles || [])
end
