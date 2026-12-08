defmodule OollWeb.TeamLive.Index do
  @moduledoc "Your teams and organisations, and creating one."
  use OollWeb, :live_view

  alias Ooll.Orgs
  alias Ooll.Orgs.Organisation
  alias OollWeb.LiveHooks

  @impl true
  def mount(_params, _session, socket) do
    user = LiveHooks.current_user(socket)
    orgs = Orgs.list_for_user(user)

    summaries =
      Map.new(orgs, &{&1.id, &1 |> Orgs.shipped_summary() |> Map.values() |> Enum.sum()})

    {:ok, assign(socket, page_title: "Teams", orgs: orgs, summaries: summaries)}
  end

  @impl true
  def handle_params(_params, _url, socket) do
    form =
      if socket.assigns.live_action == :new,
        do: to_form(Orgs.change_org(%Organisation{kind: "team"}))

    {:noreply, assign(socket, form: form)}
  end

  @impl true
  def handle_event("validate", %{"organisation" => p}, socket) do
    {:noreply,
     assign(socket,
       form:
         to_form(Orgs.change_org(%Organisation{}, with_slug(p)) |> Map.put(:action, :validate))
     )}
  end

  def handle_event("create", %{"organisation" => p}, socket) do
    case Orgs.create_org(LiveHooks.current_user(socket), with_slug(p)) do
      {:ok, org} -> {:noreply, push_navigate(socket, to: ~p"/teams/#{org.slug}")}
      {:error, cs} -> {:noreply, assign(socket, form: to_form(cs))}
    end
  end

  defp with_slug(%{"slug" => s} = p) when s not in [nil, ""], do: p
  defp with_slug(p), do: Map.put(p, "slug", Ooll.Slug.slugify(p["name"] || ""))

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} active="teams" shell={:page}>
      <div class="page-mid">
        <div class="row between" style="flex-wrap:wrap;gap:10px">
          <.header icon="users">
            Teams<:subtitle>
              What your team shipped, in one quiet place. Great for showing the boss.
            </:subtitle>
          </.header>
          <.link patch={~p"/teams/new"} class="btn btn-primary"><.ico name="plus" class="icon-14" />
          New team</.link>
        </div>
        <div class="fgrid two">
          <.link :for={o <- @orgs} navigate={~p"/teams/#{o.slug}"} class="card space-card">
            <.pj_av name={o.name} color={o.avatar_color} class="sp-ico" />
            <div>
              <div class="sp-name">{o.name}<.vb :if={o.verified} kind="org" /></div><div class="sp-sub">
                {@summaries[o.id]} inputs this week · {o.kind}
              </div>
            </div>
          </.link>
        </div>
        <div :if={@orgs == []} class="card empty" style="padding:24px">
          <p class="semi">No teams yet</p>
          <p class="t-sm fg2">
            Create a team, add colleagues by username, and see everything they post as inputs, grouped by day.
          </p>
        </div>
      </div>
    </Layouts.app>

    <div :if={@form} class="modal-root">
      <div class="modal-backdrop" phx-click={JS.patch(~p"/teams")}></div>
      <div class="modal" role="dialog" aria-modal="true">
        <div class="modal-head">
          <h2 class="h-label"><.ico name="users" class="icon-14" /><span>New team</span></h2>
        </div>
        <.form for={@form} phx-change="validate" phx-submit="create" class="fgrid">
          <.input field={@form[:name]} label="Name" icon="users" placeholder="Harth Studio" />
          <.input field={@form[:description]} type="textarea" label="About" icon="info" rows="2" />
          <.input
            field={@form[:kind]}
            type="select"
            label="Kind"
            icon="building"
            options={[{"Team", "team"}, {"Organisation", "org"}]}
          />
          <div class="row gap8" style="justify-content:flex-end">
            <.link patch={~p"/teams"} class="btn btn-ghost">Cancel</.link>
            <.button variant="primary">Create</.button>
          </div>
        </.form>
      </div>
    </div>
    """
  end
end
