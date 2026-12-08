defmodule OollWeb.InputComposer do
  @moduledoc """
  Post an input to a project: title, body (markdown), kind, version tag,
  optional +/- change lines and up to 10 images (resized to WebP, EXIF stripped).
  Anyone can post: owner, contributors and the community.
  """
  use OollWeb, :live_component

  alias Ooll.{Inputs, Media, RateLimit}
  alias Ooll.Inputs.Input

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> assign(expanded: false, error: nil)
     |> allow_upload(:images,
       accept: ~w(.jpg .jpeg .png .webp .gif .heic .avif),
       max_entries: Inputs.max_images(),
       max_file_size: Media.max_bytes()
     )}
  end

  @impl true
  def update(assigns, socket) do
    socket =
      socket
      |> assign(assigns)
      |> assign_new(:projects, fn -> [] end)
      |> assign_new(:expanded, fn -> false end)
      |> assign_new(:compact, fn -> true end)

    socket =
      if socket.assigns[:form],
        do: socket,
        else:
          assign(
            socket,
            :form,
            to_form(Inputs.change_input(%Input{project_id: socket.assigns[:selected_id]}),
              as: :input
            )
          )

    {:ok, assign(socket, :expanded, socket.assigns.expanded || !socket.assigns.compact)}
  end

  @impl true
  def handle_event("expand", _, socket), do: {:noreply, assign(socket, expanded: true)}
  def handle_event("collapse", _, socket), do: {:noreply, assign(socket, expanded: false)}

  def handle_event("validate", %{"input" => params}, socket) do
    cs =
      Inputs.change_input(%Input{}, Map.put(params, "project_id", project_id(socket, params)))
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, form: to_form(cs, as: :input), expanded: true)}
  end

  def handle_event("cancel-upload", %{"ref" => ref}, socket) do
    {:noreply, cancel_upload(socket, :images, ref)}
  end

  def handle_event("save", %{"input" => params}, socket) do
    user = socket.assigns.user

    with %{} = project <- find_project(socket, params),
         :ok <- RateLimit.check(:post, user.id),
         {:ok, images} <- store_images(socket) do
      case Inputs.create_input(user, project, params, images) do
        {:ok, input} ->
          send(self(), {:input_posted, input})

          {:noreply,
           socket
           |> assign(
             form: to_form(Inputs.change_input(%Input{}), as: :input),
             expanded: !socket.assigns.compact,
             error: nil
           )}

        {:error, %Ecto.Changeset{} = cs} ->
          {:noreply, assign(socket, form: to_form(Map.put(cs, :action, :insert), as: :input))}

        {:error, _} ->
          {:noreply, assign(socket, error: "Couldn't post right now, please try again.")}
      end
    else
      nil ->
        {:noreply, assign(socket, error: "Pick a project to post this input to.")}

      {:error, :rate_limited} ->
        {:noreply, assign(socket, error: "You're posting fast. Wait a minute and try again.")}

      {:error, :invalid_image} ->
        {:noreply,
         assign(socket, error: "One of the images couldn't be read. Try a JPG, PNG or WebP.")}
    end
  end

  defp project_id(socket, params) do
    case socket.assigns[:project] do
      %{id: id} -> id
      _ -> params["project_id"]
    end
  end

  defp find_project(socket, params) do
    case socket.assigns[:project] do
      %{} = p ->
        p

      _ ->
        case params["project_id"] do
          id when id in [nil, ""] -> nil
          id -> Ooll.Repo.get(Ooll.Projects.Project, id)
        end
    end
  end

  defp store_images(socket) do
    results =
      consume_uploaded_entries(socket, :images, fn %{path: path}, entry ->
        case Media.store(path, :input) do
          {:ok, meta} ->
            {:ok,
             {:ok, Map.put(meta, :alt, Path.rootname(entry.client_name) |> String.slice(0, 120))}}

          {:error, e} ->
            {:ok, {:error, e}}
        end
      end)

    if Enum.any?(results, &match?({:error, _}, &1)),
      do: {:error, :invalid_image},
      else: {:ok, Enum.map(results, fn {:ok, m} -> m end)}
  end

  defp upload_error(:too_large),
    do: "That image is too big (max #{div(Media.max_bytes(), 1_000_000)} MB)."

  defp upload_error(:too_many_files), do: "Up to #{Inputs.max_images()} images per input."
  defp upload_error(:not_accepted), do: "Only JPG, PNG, WebP, GIF, HEIC or AVIF images."
  defp upload_error(e), do: to_string(e)

  @impl true
  def render(assigns) do
    ~H"""
    <section
      class={["card", @compact && "post-composer", !@compact && "form-card"]}
      style={@expanded && @compact && "flex-direction:column;align-items:stretch"}
    >
      <.form
        for={@form}
        id={"#{@id}-form"}
        phx-change="validate"
        phx-submit="save"
        phx-target={@myself}
        style="display:contents"
        multipart
      >
        <div class="row gap10" style="width:100%;align-items:center">
          <.av user={@user} />
          <div class="box" style="height:auto;min-height:38px">
            <input
              type="text"
              name={@form[:title].name}
              value={@form[:title].value}
              placeholder={
                if @project,
                  do:
                    "Post an input to #{@project.title}. Anyone can, owner, contributors and the community.",
                  else: "Title of your input…"
              }
              phx-focus="expand"
              phx-target={@myself}
              maxlength="120"
              autocomplete="off"
              aria-label="Input title"
            />
          </div>
          <div class="composer-tools">
            <label class="btn-icon" aria-label="Add photos" style="cursor:pointer">
              <.ico name="image" /><.live_file_input
                upload={@uploads.images}
                class="sr-only"
                style="display:none"
              />
            </label>
          </div>
          <button class="btn btn-primary" type="submit" phx-disable-with="Posting…"><.ico
            name="send"
            class="icon-14"
          /> Post</button>
        </div>

        <div :if={@expanded} class="fgrid" style="width:100%;margin-top:12px">
          <.error :for={msg <- Enum.map(@form[:title].errors, &translate_error/1)}>{msg}</.error>
          <div :if={!@project} class="field">
            <label for={"#{@id}-project"}><.ico name="layers" class="icon-14" />Project</label>
            <select id={"#{@id}-project"} name="input[project_id]" class="select">
              <option value="">Choose a project…</option>
              <option
                :for={p <- @projects}
                value={p.id}
                selected={to_string(p.id) == to_string(@form[:project_id].value)}
              >
                {p.title}
              </option>
            </select>
            <span class="help">Inputs always belong to a project. Open any project page to post there.</span>
          </div>
          <.input
            field={@form[:body]}
            type="textarea"
            placeholder="What did you build, test or learn? Markdown works."
            rows="4"
            aria-label="Body"
          />
          <div class="fgrid two">
            <.input
              field={@form[:kind]}
              type="select"
              label="Kind"
              icon="tag"
              options={Enum.map(Input.kinds(), &{String.capitalize(kind_label(&1)), &1})}
            />
            <.input
              field={@form[:version_tag]}
              label="Version (optional)"
              icon="branch"
              placeholder="v0.7"
            />
          </div>
          <.input
            field={@form[:changes_text]}
            type="textarea"
            label="Changes (optional)"
            icon="layers"
            class="textarea mono"
            rows="3"
            placeholder="+ water reminders every 90 min\n- email wall before the first workout"
            help="One per line. Start with + for added, - for removed."
          />
          <div class="upload-drop" phx-drop-target={@uploads.images.ref}>
            <.ico name="image" class="icon-14" />
            Drop up to {Inputs.max_images()} photos here, or use the photo button
            <div :if={@uploads.images.entries != []} class="thumbs">
              <div :for={entry <- @uploads.images.entries} class="thumb">
                <.live_img_preview entry={entry} />
                <button
                  type="button"
                  phx-click="cancel-upload"
                  phx-value-ref={entry.ref}
                  phx-target={@myself}
                  aria-label="Remove"
                ><.ico name="close" class="icon-12" /></button>
                <progress value={entry.progress} max="100"></progress>
              </div>
            </div>
            <p :for={err <- upload_errors(@uploads.images)} class="field-error">
              {upload_error(err)}
            </p>
            <%= for entry <- @uploads.images.entries, err <- upload_errors(@uploads.images, entry) do %>
              <p class="field-error">{entry.client_name}: {upload_error(err)}</p>
            <% end %>
          </div>
          <p :if={@error} class="field-error">{@error}</p>
          <div :if={@compact} class="row gap8" style="justify-content:flex-end">
            <button type="button" class="btn btn-ghost" phx-click="collapse" phx-target={@myself}>Cancel</button>
          </div>
        </div>
      </.form>
    </section>
    """
  end
end
