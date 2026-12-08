defmodule OollWeb.TeamLive.Show do
  @moduledoc "What my team shipped: team inputs grouped by day, per-member filter and weekly counts."
  use OollWeb, :live_view

  alias Ooll.{Orgs, Inputs, Accounts}
  alias OollWeb.LiveHooks

  @page 15

  @impl true
  def mount(%{"slug" => slug}, _session, socket) do
    user = LiveHooks.current_user(socket)
    org = Orgs.get_by_slug(slug) || raise OollWeb.NotFound
    unless Orgs.role(org, user) || user.is_admin, do: raise(OollWeb.NotFound)

    {:ok,
     socket
     |> assign(org: org, page_title: org.name, lead: Orgs.lead?(org, user), add_error: nil)
     |> load_team()}
  end

  defp load_team(socket) do
    org = socket.assigns.org

    assign(socket,
      members: Orgs.members(org),
      week: Orgs.shipped_summary(org, 7),
      active: Orgs.active_projects(org, 7),
      look: Orgs.needs_a_look(org)
    )
  end

  @impl true
  def handle_params(params, _url, socket) do
    member = params["m"] && Enum.find(socket.assigns.members, &(&1.user.username == params["m"]))
    days = if params["p"] == "month", do: 30, else: 7

    {:noreply,
     socket
     |> assign(
       member: member,
       period: params["p"] || "week",
       days: days,
       offset: 0,
       more: true,
       last_day: nil
     )
     |> stream(:inputs, [], reset: true)
     |> load()}
  end

  defp load(%{assigns: %{more: false}} = socket), do: socket

  defp load(socket) do
    a = socket.assigns
    user = LiveHooks.current_user(socket)
    ids = Orgs.team_input_ids(a.org, a.member && a.member.user_id, a.days, a.offset, @page)
    inputs = ids |> Inputs.get_many(user.id) |> Inputs.order_as(ids)

    # Mark the first input of each day so the template can print a day header.
    {rows, last} =
      Enum.map_reduce(inputs, a.last_day, fn i, last ->
        d = DateTime.to_date(i.inserted_at)
        {%{id: i.id, input: i, day: if(d != last, do: d)}, d}
      end)

    socket
    |> LiveHooks.track("input", ids)
    |> stream(:inputs, rows)
    |> assign(
      offset: a.offset + length(ids),
      more: length(ids) == @page,
      last_day: last,
      empty: a.offset == 0 and ids == []
    )
  end

  @impl true
  def handle_event("load-more", _, socket), do: {:noreply, load(socket)}

  def handle_event("add-member", %{"username" => username, "title" => title}, socket) do
    with true <- socket.assigns.lead,
         %{} = u <- Accounts.get_user_by_username(String.trim_leading(String.trim(username), "@")) do
      Orgs.add_member(socket.assigns.org, u, "member", blank(title))
      {:noreply, socket |> assign(add_error: nil) |> load_team()}
    else
      _ -> {:noreply, assign(socket, add_error: "No one with that username.")}
    end
  end

  def handle_event("remove-member", %{"id" => id}, socket) do
    if socket.assigns.lead, do: Orgs.remove_member(socket.assigns.org, String.to_integer(id))
    {:noreply, load_team(socket)}
  end

  @impl true
  def handle_info(_, socket), do: {:noreply, socket}

  defp blank(""), do: nil
  defp blank(v), do: v

  defp q(assigns, changes) do
    params =
      %{"m" => assigns.member && assigns.member.user.username, "p" => assigns.period}
      |> Map.merge(changes)
      |> Enum.reject(fn {k, v} -> v in [nil, ""] or (k == "p" and v == "week") end)

    if params == [],
      do: ~p"/teams/#{assigns.org.slug}",
      else: ~p"/teams/#{assigns.org.slug}?#{params}"
  end

  defp role_cls(r),
    do: if(r == "owner", do: "owner", else: if(r == "contributor", do: "contrib", else: "comm"))

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} active="teams">
      <div class="team-head">
        <div class="grow">
          <div class="path-mono"><.link navigate={~p"/teams"}>team</.link> / {@org.slug}</div>
          <h1 class="h-label">
            <.ico name="building" class="icon-14" /><span>{@org.name}</span><.vb
              :if={@org.verified}
              kind="org"
            />
          </h1>
          <p class="t-sm fg2 mt4">{@org.description || "What the team shipped."}</p>
        </div>
        <div class="team-stats">
          <div class="team-stat">
            <div class="n">{@week |> Map.values() |> Enum.sum()}</div><div class="l">Inputs, 7d</div>
          </div>
          <div class="team-stat">
            <div class="n">{length(@members)}</div><div class="l">People</div>
          </div>
          <div class="team-stat">
            <div class="n">{@active}</div><div class="l">Active projects</div>
          </div>
        </div>
      </div>
      <div class="filter-row" style="margin:12px 0 16px">
        <.link patch={q(assigns, %{"m" => nil})} class={["filter", is_nil(@member) && "on"]}>Everyone</.link>
        <.link
          :for={m <- @members}
          patch={q(assigns, %{"m" => m.user.username})}
          class={["filter", @member && @member.id == m.id && "on"]}
        >{m.user.name |> String.split(" ") |> hd()}</.link>
        <.link
          patch={q(assigns, %{"p" => if(@period == "week", do: "month", else: "week")})}
          class="filter"
        ><.ico name="calendar" class="icon-14" /> {if @period == "week",
          do: "This week",
          else: "Last 30 days"}</.link>
      </div>

      <div
        id="team-inputs"
        class="stream"
        phx-update="stream"
        phx-viewport-bottom={@more && "load-more"}
      >
        <div
          :for={{dom_id, r} <- @streams.inputs}
          id={dom_id}
          class={["item", role_cls(r.input.author_role)]}
        >
          <div :if={r.day} class="day-label">
            <.ico name="calendar" class="icon-12" /> {day_label(r.input.inserted_at)}
          </div>
          <.input_card input={r.input} id={"tc-#{r.id}"} />
        </div>
      </div>
      <.endless more={@more} empty={@empty} empty_text="Nothing shipped in this period yet." />

      <:rail>
        <section class="card rail-card">
          <div class="rail-head">
            <.hlabel icon="users">The team</.hlabel>
          </div>
          <div :for={m <- @members} class="member" style="justify-content:space-between">
            <.link navigate={~p"/u/#{m.user.username}"} class="row gap8">
              <.av user={m.user} size="av-sm" />
              <div>
                <div class="nm">{m.user.name}</div><div class="rl2">
                  {m.title || m.role}{if m.user_id == @current_scope.user.id, do: " · you"} · {Map.get(
                    @week,
                    m.user_id,
                    0
                  )} this week
                </div>
              </div>
            </.link>
            <button
              :if={@lead && m.role != "lead"}
              type="button"
              class="btn-icon"
              phx-click="remove-member"
              phx-value-id={m.user_id}
              data-confirm={"Remove #{m.user.name}?"}
              aria-label="Remove"
            ><.ico name="close" class="icon-14" /></button>
          </div>
          <form :if={@lead} phx-submit="add-member" class="fgrid mt12">
            <input name="username" class="input" placeholder="@username" required />
            <input name="title" class="input" placeholder="Title (optional)" />
            <button class="btn btn-soft"><.ico name="userplus" class="icon-14" /> Add to team</button>
            <p :if={@add_error} class="field-error">{@add_error}</p>
          </form>
        </section>
        <section :if={@look != []} class="card rail-card">
          <div class="rail-head">
            <.hlabel icon="eye">Needs a look</.hlabel><span class="tag tag-trend">{length(@look)}</span>
          </div>
          <.link :for={i <- @look} navigate={"/" <> i.short_id} class="rail-link">
            <.av user={i.author} size="av-sm" />
            <div>
              <div class="t">{i.title}</div><div class="s">
                {i.project.title} · {i.comments_count} comments
              </div>
            </div>
          </.link>
        </section>
      </:rail>
    </Layouts.app>
    """
  end
end
