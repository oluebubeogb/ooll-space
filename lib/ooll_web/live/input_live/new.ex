defmodule OollWeb.InputLive.New do
  @moduledoc "Post a new input to any project (?project=slug preselects one)."
  use OollWeb, :live_view

  alias Ooll.Projects
  alias OollWeb.LiveHooks

  @impl true
  def mount(params, _session, socket) do
    user = LiveHooks.current_user(socket)
    preselected = params["project"] && Projects.get_project_by_slug(params["project"])

    projects =
      ([preselected] ++
         Projects.projects_built_by(user) ++
         Projects.projects_contributing(user) ++ Projects.frequented(user.id, 12))
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq_by(& &1.id)

    {:ok, assign(socket, page_title: "New input", projects: projects, preselected: preselected)}
  end

  @impl true
  def handle_info({:input_posted, input}, socket) do
    {:noreply,
     socket
     |> put_flash(:info, "Posted. Share ooll.space/#{input.short_id}")
     |> push_navigate(to: "/" <> input.short_id)}
  end

  def handle_info(_, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} shell={:page}>
      <div class="page-narrow">
        <div class="pagehead-plain">
          <.header icon="plus">
            New input
            <:subtitle>
              An update, a milestone, a question. Every input gets its own short link.
            </:subtitle>
          </.header>
        </div>
        <%= if @projects == [] do %>
          <section class="card" style="padding:20px">
            <p class="t-sm fg2">
              You aren't on any project yet. Start one, or open a project you like and post to it.
            </p>
            <div class="row gap8 mt12">
              <.link navigate={~p"/projects/new"} class="btn btn-primary"><.ico
                name="plus"
                class="icon-14"
              /> Start a project</.link>
              <.link navigate={~p"/trending"} class="btn btn-ghost"><.ico
                name="chart"
                class="icon-14"
              /> Browse trending</.link>
            </div>
          </section>
        <% else %>
          <.live_component
            module={OollWeb.InputComposer}
            id="new-input"
            user={@current_scope.user}
            project={nil}
            projects={@projects}
            selected_id={@preselected && @preselected.id}
            compact={false}
          />
          <p class="t-xs muted mt8">
            Not listed? Open the project page and post from there, or <.link
              navigate={~p"/projects/new"}
              class="semi"
            >start a new project</.link>.
          </p>
        <% end %>
      </div>
    </Layouts.app>
    """
  end
end
