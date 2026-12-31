defmodule OollWeb.SpaceLive.Settings do
  @moduledoc "Space settings: profile details and meeting settings in one admin-only page."
  use OollWeb, :live_view

  alias Ooll.{Spaces, Meetings}
  alias OollWeb.LiveHooks

  @impl true
  def mount(%{"slug" => slug}, _session, socket) do
    user = LiveHooks.current_user(socket)
    space = Spaces.get_space_by_slug(slug) || raise OollWeb.NotFound

    if Spaces.admin?(space, user) do
      {:ok,
       socket
       |> assign(
         space: space,
         page_title: "Settings · #{space.name}",
         meta: %{
           title: "Settings · #{space.name} · Space on ooll.space",
           description: "Space settings for #{space.name}."
         },
         form: to_form(Spaces.change_space(space)),
         meeting_settings: Meetings.settings(space),
         meetings_enabled: Meetings.enabled?
       )}
    else
      {:ok,
       socket
       |> put_flash(:error, "Only Space admins can open settings.")
       |> push_navigate(to: ~p"/s/#{space.slug}")}
    end
  end

  @impl true
  def handle_event("validate-space", %{"space" => params}, socket) do
    changeset =
      socket.assigns.space
      |> Spaces.change_space(params)
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, form: to_form(changeset))}
  end

  def handle_event("save-space", %{"space" => params}, socket) do
    user = LiveHooks.current_user(socket)

    case Spaces.update_space(socket.assigns.space, user, params) do
      {:ok, space} ->
        {:noreply,
         socket
         |> assign(space: space, page_title: "Settings · #{space.name}", form: to_form(Spaces.change_space(space)))
         |> put_flash(:info, "Space settings saved")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply,
         socket
         |> assign(form: to_form(changeset))
         |> put_flash(:error, "Check the Space details.")}

      _ ->
        {:noreply, put_flash(socket, :error, "Could not save Space settings.")}
    end
  end

  def handle_event("save-meeting-settings", %{"settings" => attrs}, socket) do
    user = LiveHooks.current_user(socket)

    case Meetings.update_space_settings(socket.assigns.space, user, attrs) do
      {:ok, _space} ->
        space = Spaces.get_space_by_slug(socket.assigns.space.slug) || socket.assigns.space

        {:noreply,
         socket
         |> assign(space: space, meeting_settings: Meetings.settings(space))
         |> put_flash(:info, "Meeting settings saved")}

      _ ->
        {:noreply, put_flash(socket, :error, "Could not save meeting settings.")}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} active="spaces" shell={:page}>
      <div class="page-mid">
        <div class="row between" style="flex-wrap:wrap;gap:10px">
          <div>
            <div class="row gap8" style="align-items:center;flex-wrap:wrap">
              <.link
                navigate={~p"/s/#{@space.slug}"}
                aria-label="Back to #{@space.name}"
                class="row"
                style="align-items:center"
              >
                <.ico name="back" class="icon-14" />
              </.link>
              <.link navigate={~p"/s/#{@space.slug}"} class="t-sm" style="color:var(--link)">
                {@space.name}
              </.link>
            </div>
            <h1 class="h-label" style="font-size:18px;margin-top:4px">
              <.ico name="settings" class="icon-14" /><span>Space settings</span>
            </h1>
            <p class="t-xs muted" style="margin-top:2px">
              Edit the Space details and meeting rules in one place.
            </p>
          </div>
        </div>

        <div class="fgrid" style="margin-top:12px;gap:12px">
          <section class="panel" style="padding:16px">
            <div class="rail-head" style="padding:0 0 8px">
              <.hlabel icon="spaces">Space details</.hlabel>
            </div>
            <.form
              for={@form}
              id="space-settings-form"
              phx-change="validate-space"
              phx-submit="save-space"
              class="fgrid"
            >
              <.input field={@form[:name]} label="Name" icon="spaces" placeholder="Naija Health Builders" />
              <.input
                field={@form[:description]}
                type="textarea"
                label="About"
                icon="info"
                rows="3"
                placeholder="Who it's for and what people share here."
              />
              <div class="fgrid two">
                <.input
                  field={@form[:visibility]}
                  type="select"
                  label="Visibility"
                  icon="lock"
                  options={[
                    {"Public, anyone can join", "public"},
                    {"Private, join by request", "private"}
                  ]}
                />
                <.input
                  field={@form[:kind]}
                  type="select"
                  label="Kind"
                  icon="users"
                  options={[{"Community", "community"}, {"Team", "team"}]}
                />
              </div>
              <div class="row gap8" style="justify-content:flex-end">
                <.link navigate={~p"/s/#{@space.slug}"} class="btn btn-ghost">Cancel</.link>
                <.button variant="primary">Save Space details</.button>
              </div>
            </.form>
          </section>

          <section :if={@meetings_enabled} class="panel" style="padding:16px">
            <div class="rail-head" style="padding:0 0 8px">
              <.hlabel icon="video">Meeting settings</.hlabel>
            </div>
            <form id="meeting-settings-form" phx-submit="save-meeting-settings" class="fgrid" style="gap:10px">
              <div>
                <div class="t-xs muted">Roles that can start meetings</div>
                <div class="chk-row" style="margin-top:6px">
                  <label :for={r <- ~w(admin partner moderator member)} class="row gap6 t-sm" style="display:flex">
                    <input
                      type="checkbox"
                      name="settings[starter_roles][]"
                      value={r}
                      checked={r in (@space.meeting_starter_roles || ~w(admin partner moderator))}
                    /> {r}
                  </label>
                </div>
              </div>
              <div class="fgrid two">
                <div>
                  <label for="meet-mode" class="t-xs muted">Default start mode</label>
                  <select id="meet-mode" name="settings[default_start_mode]" class="select">
                    <option
                      value="manual"
                      selected={(@meeting_settings["default_start_mode"]) == "manual"}
                    >Manual, host presses start</option>
                    <option value="auto" selected={(@meeting_settings["default_start_mode"]) == "auto"}>
                      Auto, starts at the time
                    </option>
                  </select>
                </div>
                <div>
                  <label for="meet-max" class="t-xs muted">Max participants</label>
                  <input
                    id="meet-max"
                    type="number"
                    min="2"
                    max="200"
                    name="settings[max_participants]"
                    value={(@meeting_settings["max_participants"])}
                    class="input"
                  />
                </div>
              </div>
              <label class="row gap6 t-sm" style="display:flex">
                <input
                  type="checkbox"
                  name="settings[allow_screenshare]"
                  value="true"
                  checked={(@meeting_settings["allow_screenshare"]) != false}
                /> Allow screen share
              </label>
              <div class="row gap8" style="justify-content:flex-end">
                <button class="btn btn-primary">Save meeting settings</button>
              </div>
            </form>
          </section>
        </div>
      </div>
    </Layouts.app>
    """
  end
end
