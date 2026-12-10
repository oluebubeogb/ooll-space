defmodule OollWeb.SavedLive do
  @moduledoc "Inputs you bookmarked."
  use OollWeb, :live_view

  alias Ooll.Inputs
  alias OollWeb.LiveHooks

  @page 10

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket |> assign(page_title: "Saved", offset: 0, more: true) |> stream(:inputs, []) |> load()}
  end

  defp load(%{assigns: %{more: false}} = socket), do: socket

  defp load(socket) do
    user = LiveHooks.current_user(socket)
    inputs = Inputs.list_saved(user.id, socket.assigns.offset, @page)

    socket
    |> LiveHooks.track("input", Enum.map(inputs, & &1.id))
    |> stream(:inputs, inputs)
    |> assign(
      offset: socket.assigns.offset + length(inputs),
      more: length(inputs) == @page,
      empty: socket.assigns.offset == 0 and inputs == []
    )
  end

  @impl true
  def handle_event("load-more", _, socket), do: {:noreply, load(socket)}

  @impl true
  def handle_info(_, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={@nav} active="saved">
      <div class="page-lead">
        <.hlabel icon="bookmark" tag="h1">Saved</.hlabel>
        <p>Inputs you bookmarked. Only you can see this list.</p>
      </div>
      <div id="saved" class="feed" phx-update="stream" phx-viewport-bottom={@more && "load-more"}>
        <.input_card :for={{dom_id, i} <- @streams.inputs} input={i} id={dom_id} />
      </div>
      <.endless
        more={@more}
        empty={@empty}
        empty_text="Nothing saved yet. Use the bookmark on any input page."
      />
    </Layouts.app>
    """
  end
end
