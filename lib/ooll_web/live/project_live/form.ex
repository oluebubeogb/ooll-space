defmodule OollWeb.ProjectLive.Form do
  @moduledoc "Create or edit a project: details, links, open roles, cover image and members."
  use OollWeb, :live_view

  alias Ooll.{Projects, Media, RateLimit}
  alias Ooll.Projects.Project
  alias OollWeb.LiveHooks

  @impl true
  def mount(params, _session, socket) do
    socket =
      socket
      |> allow_upload(:cover,
        accept: ~w(.jpg .jpeg .png .webp .avif .heic),
        max_entries: 1,
        max_file_size: Media.max_bytes()
      )

    {:ok, apply_action(socket, socket.assigns.live_action, params)}
  end

  defp apply_action(socket, :new, _params) do
    project = %Project{links: [], roles: [], stage: "idea"}

    socket
    |> assign(page_title: "Start a project", project: project, members: [])
    |> assign_form(Projects.change_project(project), "", "")
  end

  defp apply_action(socket, :edit, %{"slug" => slug}) do
    user = LiveHooks.current_user(socket)
    project = Projects.get_project_by_slug(slug) || raise OollWeb.NotFound
    unless Projects.can_edit?(project, user), do: raise(OollWeb.NotFound)

    socket
    |> assign(
      page_title: "Edit #{project.title}",
      project: project,
      members: Projects.contributors(project)
    )
    |> assign_form(
      Projects.change_project(project),
      Projects.links_text(project),
      Projects.roles_text(project)
    )
  end

  defp assign_form(socket, cs, links_text, roles_text) do
    assign(socket, form: to_form(cs), links_text: links_text, roles_text: roles_text)
  end

  @impl true
  def handle_event("validate", %{"project" => params}, socket) do
    cs = socket.assigns.project |> Projects.change_project(params) |> Map.put(:action, :validate)
    {:noreply, assign_form(socket, cs, params["links_text"] || "", params["roles_text"] || "")}
  end

  def handle_event("cancel-cover", %{"ref" => ref}, socket),
    do: {:noreply, cancel_upload(socket, :cover, ref)}

  def handle_event("save", %{"project" => params}, socket) do
    user = LiveHooks.current_user(socket)

    params =
      Map.update(params, "country", nil, &(&1 |> to_string() |> String.upcase() |> blank()))

    result =
      case socket.assigns.live_action do
        :new ->
          with :ok <- RateLimit.check(:post, user.id), do: Projects.create_project(user, params)

        :edit ->
          Projects.update_project(socket.assigns.project, params)
      end

    case result do
      {:ok, project} ->
        project = save_cover(socket, project)

        {:noreply,
         socket |> put_flash(:info, "Saved") |> push_navigate(to: ~p"/p/#{project.slug}")}

      {:error, %Ecto.Changeset{} = cs} ->
        {:noreply,
         assign_form(socket, cs, params["links_text"] || "", params["roles_text"] || "")}

      {:error, :rate_limited} ->
        {:noreply, put_flash(socket, :error, "Slow down a little and try again.")}
    end
  end

  def handle_event("remove-member", %{"id" => id}, socket) do
    :ok = Projects.remove_member(socket.assigns.project, String.to_integer(id))
    {:noreply, assign(socket, members: Projects.contributors(socket.assigns.project))}
  end

  defp blank(""), do: nil
  defp blank(v), do: v

  defp save_cover(socket, project) do
    keys =
      consume_uploaded_entries(socket, :cover, fn %{path: path}, _entry ->
        case Media.store(path, :cover) do
          {:ok, %{key: key}} -> {:ok, key}
          _ -> {:ok, nil}
        end
      end)

    case Enum.reject(keys, &is_nil/1) do
      [key | _] ->
        if project.cover_key, do: Media.delete(project.cover_key)
        {:ok, p} = Projects.set_cover(project, key)
        p

      [] ->
        project
    end
  end

  defp stage_options, do: Enum.map(Project.stages(), &{String.capitalize(&1), &1})

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} shell={:page}>
      <div class="page-narrow">
        <.header icon={if @live_action == :new, do: "plus", else: "edit"}>
          {if @live_action == :new, do: "Start a project", else: "Edit #{@project.title}"}
          <:subtitle>
            Ideas count too. Genres are worked out from your description and the discussion, no need to pick.
          </:subtitle>
        </.header>

        <.form
          for={@form}
          id="project-form"
          phx-change="validate"
          phx-submit="save"
          class="card fgrid"
          style="padding:20px"
        >
          <div class="fgrid two">
            <.input
              field={@form[:title]}
              label="Name"
              icon="layers"
              placeholder="FITTapp"
              maxlength="60"
            />
            <.input
              field={@form[:stage]}
              type="select"
              label="Stage"
              icon="chart"
              options={stage_options()}
            />
          </div>
          <.input
            field={@form[:pitch]}
            label="One-line pitch"
            icon="spark"
            placeholder="Offline-first fitness plans for Nigerian gyms and home workouts."
            maxlength="280"
          />
          <.input
            field={@form[:description]}
            type="textarea"
            label="Description"
            icon="info"
            rows="7"
            placeholder="What it does, who it's for, what's next. Markdown works."
            help="Markdown supported. Links open in a new tab."
          />
          <div class="fgrid two">
            <.input field={@form[:location]} label="City" icon="pin" placeholder="Lagos" />
            <.input
              field={@form[:country]}
              type="select"
              label="Country"
              icon="globe"
              prompt="Choose"
              options={Enum.map(countries(), fn {c, n} -> {n, c} end)}
            />
          </div>
          <div class="fgrid two">
            <.input field={@form[:version_tag]} label="Version tag" icon="tag" placeholder="v0.1" />
            <.input
              :if={@live_action == :edit}
              field={@form[:slug]}
              label="Link"
              icon="link"
              help={"#{display_host()}/p/…"}
            />
          </div>
          <div class="field">
            <label for="links_text"><.ico name="link" class="icon-14" />Links</label>
            <textarea
              id="links_text"
              name="project[links_text]"
              class="textarea"
              rows="3"
              placeholder="https://github.com/you/project\nhttps://yourproject.com"
            >{@links_text}</textarea>
            <p class="help">
              One per line. GitHub repos show stars and last push; sites get a preview card.
            </p>
          </div>
          <div class="field">
            <label for="roles_text"><.ico name="userplus" class="icon-14" />Looking for</label>
            <textarea
              id="roles_text"
              name="project[roles_text]"
              class="textarea"
              rows="3"
              placeholder="Android dev - Kotlin, offline sync\nGym partnerships - Lagos and Abuja"
            >{@roles_text}</textarea>
            <p class="help">
              One role per line, "Title - detail". People can request to join for a role.
            </p>
          </div>

          <div class="field">
            <label><.ico name="image" class="icon-14" />Cover image</label>
            <div
              class="upload-drop"
              style="display:flex;flex-direction:column;align-items:center;gap:10px"
              phx-drop-target={@uploads.cover.ref}
            >
              <img
                :if={@project.cover_key && @uploads.cover.entries == []}
                src={Ooll.Media.url(@project.cover_key, :cover, 640)}
                alt=""
                class="cover-prev"
              />
              <div :for={e <- @uploads.cover.entries} class="thumb" style="width:240px;height:80px">
                <.live_img_preview entry={e} />
                <button
                  type="button"
                  phx-click="cancel-cover"
                  phx-value-ref={e.ref}
                  aria-label="Remove"
                ><.ico name="close" class="icon-12" /></button>
                <p :for={err <- upload_errors(@uploads.cover, e)} class="field-error">
                  {upload_error(err)}
                </p>
              </div>
              <label class="btn btn-soft"><.ico name="upload" class="icon-14" />
              Choose image<.live_file_input upload={@uploads.cover} class="sr-only" /></label>
              <span class="t-xs muted">Wide images work best (3:1). Saved as WebP, location data removed.</span>
            </div>
          </div>

          <div class="row gap8" style="justify-content:flex-end">
            <.link
              navigate={if @project.id, do: ~p"/p/#{@project.slug}", else: ~p"/"}
              class="btn btn-ghost"
            >Cancel</.link>
            <.button variant="primary" phx-disable-with="Saving…">{if @live_action == :new,
              do: "Create project",
              else: "Save changes"}</.button>
          </div>
        </.form>

        <section :if={@live_action == :edit} class="card" style="padding:20px;margin-top:14px">
          <div class="rail-head">
            <.hlabel icon="users">Members</.hlabel><span class="mono muted">{length(@members)}</span>
          </div>
          <div :for={m <- @members} class="member" style="justify-content:space-between">
            <div class="row gap8">
              <.av user={m.user} size="av-sm" /><div>
                <div class="nm">{m.user.name}</div><div class="rl2">
                  {m.role} · {m.inputs_count} inputs
                </div>
              </div>
            </div>
            <button
              :if={m.role != "owner"}
              type="button"
              class="btn btn-ghost"
              style="height:28px"
              phx-click="remove-member"
              phx-value-id={m.user_id}
              data-confirm={"Remove #{m.user.name}?"}
            >Remove</button>
          </div>
        </section>
      </div>
    </Layouts.app>
    """
  end

  defp upload_error(:too_large), do: "That image is too large."
  defp upload_error(:not_accepted), do: "Use a JPG, PNG or WebP."
  defp upload_error(_), do: "Couldn't use that file."
end
