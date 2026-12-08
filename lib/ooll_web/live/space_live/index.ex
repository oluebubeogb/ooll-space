defmodule OollWeb.SpaceLive.Index do
  @moduledoc "Spaces directory: yours and public ones, plus creating a Space."
  use OollWeb, :live_view

  alias Ooll.Spaces
  alias Ooll.Spaces.Space
  alias OollWeb.LiveHooks

  @impl true
  def mount(_params, _session, socket) do
    user = LiveHooks.current_user(socket)
    mine = if user, do: Spaces.list_for_user(user), else: []
    mine_ids = MapSet.new(mine, & &1.id)

    {:ok,
     assign(socket,
       page_title: "Spaces",
       mine: mine,
       public: Spaces.list_public(60) |> Enum.reject(&MapSet.member?(mine_ids, &1.id))
     )}
  end

  @impl true
  def handle_params(_params, _url, socket) do
    socket =
      if socket.assigns.live_action == :new,
        do: assign(socket, form: to_form(Spaces.change_space(%Space{})), page_title: "New Space"),
        else: assign(socket, form: nil)

    {:noreply, socket}
  end

  @impl true
  def handle_event("validate", %{"space" => p}, socket) do
    {:noreply,
     assign(socket,
       form: to_form(Spaces.change_space(%Space{}, p) |> Map.put(:action, :validate))
     )}
  end

  def handle_event("create", %{"space" => p}, socket) do
    user = LiveHooks.current_user(socket)

    with :ok <- Ooll.RateLimit.check(:post, user.id),
         {:ok, space} <- Spaces.create_space(user, p) do
      {:noreply,
       socket |> put_flash(:info, "Space created") |> push_navigate(to: ~p"/s/#{space.slug}")}
    else
      {:error, %Ecto.Changeset{} = cs} -> {:noreply, assign(socket, form: to_form(cs))}
      _ -> {:noreply, put_flash(socket, :error, "Slow down a little.")}
    end
  end

  attr :space, :any, required: true

  defp space_card(assigns) do
    ~H"""
    <.link navigate={~p"/s/#{@space.slug}"} class="card space-card">
      <.pj_av name={@space.name} color={@space.avatar_color} class="sp-ico" />
      <div style="min-width:0">
        <div class="sp-name">
          {@space.name}<.vb :if={@space.verified} kind="org" /><.ico
            :if={@space.visibility == "private"}
            name="lock"
            class="icon-12"
          />
        </div>
        <div class="sp-sub">
          {num(@space.members_count)} members · {@space.inputs_shared_count} inputs shared{if @space.kind ==
                                                                                                "team",
                                                                                              do:
                                                                                                " · team"}
        </div>
        <p :if={@space.description} class="t-sm fg2 mt4 clamp-2">{@space.description}</p>
      </div>
    </.link>
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={@current_scope}
      nav={@nav}
      active="spaces"
      shell={:page}
    >
      <div class="page-mid">
        <div class="row between" style="flex-wrap:wrap;gap:10px">
          <.header icon="spaces">
            Spaces<:subtitle>
              Groups with channels and live chat. Share inputs, get honest threads.
            </:subtitle>
          </.header>
          <.link :if={@current_scope} navigate={~p"/spaces/new"} class="btn btn-primary"><.ico
            name="plus"
            class="icon-14"
          /> New Space</.link>
        </div>
        <section :if={@mine != []} class="search-sec">
          <.hlabel icon="spaces">Your Spaces</.hlabel>
          <div class="fgrid two"><.space_card :for={s <- @mine} space={s} /></div>
        </section>
        <section class="search-sec">
          <.hlabel icon="globe">Public Spaces</.hlabel>
          <div class="fgrid two"><.space_card :for={s <- @public} space={s} /></div>
          <p :if={@public == []} class="empty">No public Spaces yet. Start the first one.</p>
        </section>
      </div>
    </Layouts.app>

    <div :if={@form} class="modal-root">
      <div class="modal-backdrop" phx-click={JS.navigate(~p"/spaces")}></div>
      <div class="modal" role="dialog" aria-modal="true">
        <div class="modal-head">
          <h2 class="h-label"><.ico name="spaces" class="icon-14" /><span>New Space</span></h2>
          <.link navigate={~p"/spaces"} class="btn-icon" aria-label="Close"><.ico name="close" /></.link>
        </div>
        <.form for={@form} phx-change="validate" phx-submit="create" class="fgrid">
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
          <p class="help">Starts with #general and #show-your-inputs. You can add channels later.</p>
          <div class="row gap8" style="justify-content:flex-end">
            <.link navigate={~p"/spaces"} class="btn btn-ghost">Cancel</.link>
            <.button variant="primary">Create Space</.button>
          </div>
        </.form>
      </div>
    </div>
    """
  end
end
