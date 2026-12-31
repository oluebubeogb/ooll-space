defmodule OollWeb.CommentTree do
  @moduledoc """
  One top-level comment and its nested replies (an endless thread).
  Handles replying, "Load N more replies" and "Continue this thread →".
  New replies arrive live from the parent LiveView via `send_update/2`.
  """
  use OollWeb, :live_component

  alias Ooll.{Threads, RateLimit}

  @impl true
  def mount(socket), do: {:ok, assign(socket, replying_to: nil, error: nil)}

  @impl true
  def update(%{new_reply: reply}, socket) do
    {:ok, assign(socket, :tree, insert(socket.assigns.tree, reply))}
  end

  def update(assigns, socket) do
    socket = assign(socket, Map.drop(assigns, [:comment]))
    socket = if socket.assigns[:tree], do: socket, else: assign(socket, :tree, assigns.comment)
    {:ok, socket}
  end

  # Insert a reply under its parent (ignore duplicates).
  defp insert(%{id: pid} = node, %{parent_id: pid} = reply) do
    if Enum.any?(node.replies, &(&1.id == reply.id)),
      do: node,
      else: %{node | replies: node.replies ++ [reply], replies_count: node.replies_count + 1}
  end

  defp insert(node, reply), do: %{node | replies: Enum.map(node.replies, &insert(&1, reply))}

  defp append(%{id: pid} = node, pid, more),
    do: %{node | replies: Enum.uniq_by(node.replies ++ more, & &1.id)}

  defp append(node, pid, more),
    do: %{node | replies: Enum.map(node.replies, &append(&1, pid, more))}

  defp find(%{id: id} = node, id), do: node
  defp find(node, id), do: Enum.find_value(node.replies, &find(&1, id))

  @impl true
  def handle_event("reply-open", %{"id" => id}, socket) do
    if socket.assigns.user,
      do: {:noreply, assign(socket, replying_to: String.to_integer(id), error: nil)},
      else: {:noreply, push_navigate(socket, to: ~p"/users/log-in")}
  end

  def handle_event("reply-cancel", _, socket), do: {:noreply, assign(socket, replying_to: nil)}

  def handle_event("reply", %{"body" => body, "parent_id" => pid}, socket) do
    user = socket.assigns.user

    with :ok <- RateLimit.check(:post, user.id),
         {:ok, c} <-
           Threads.create_comment(user, socket.assigns.input, String.to_integer(pid), %{
             "body" => body
           }) do
      {:noreply,
       socket |> assign(tree: insert(socket.assigns.tree, c), replying_to: nil, error: nil)}
    else
      {:error, :rate_limited} ->
        {:noreply, assign(socket, error: "You're replying fast. Wait a minute.")}

      {:error, _} ->
        {:noreply, assign(socket, error: "Write something first.")}
    end
  end

  def handle_event("more", %{"id" => id}, socket) do
    id = String.to_integer(id)
    node = find(socket.assigns.tree, id)

    more =
      Threads.more_replies(
        id,
        length(node.replies),
        socket.assigns.user && socket.assigns.user.id
      )

    {:noreply, assign(socket, :tree, append(socket.assigns.tree, id, more))}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id} class="thread-root">
      <.cnode
        c={@tree}
        roles={@roles}
        myself={@myself}
        replying_to={@replying_to}
        error={@error}
        short_id={@input.short_id}
        max_depth={@base_depth + Threads.max_depth()}
      />
    </div>
    """
  end

  attr :c, :any, required: true
  attr :roles, :map, required: true
  attr :myself, :any, required: true
  attr :replying_to, :any
  attr :error, :any
  attr :short_id, :string
  attr :max_depth, :integer

  def cnode(assigns) do
    c = assigns.c
    hidden_more = c.replies_count - length(c.replies)

    assigns =
      assign(assigns,
        hidden_more: hidden_more,
        continue: c.replies_count > 0 and c.replies == [] and c.depth >= assigns.max_depth,
        role: Map.get(assigns.roles, c.author_id)
      )

    ~H"""
    <div class="node" id={"c-#{@c.id}"}>
      <div class="cmt">
        <.link navigate={~p"/u/#{@c.author.username}"}><.av user={@c.author} /></.link>
        <div style="min-width:0">
          <div class="c-head">
            <.uname user={@c.author} />
            <.role_tag :if={@role} role={if @role == "owner", do: "owner", else: "contributor"} />
            <span>·</span><span>{ago(@c.inserted_at)}</span>
          </div>
          <div class="cmt-text">
            <%= if @c.hidden_at do %>
              <span class="muted">[removed by a moderator]</span>
            <% else %>
              {linkify(@c.body)}
            <% end %>
          </div>
          <div class="cmt-foot">
            <.react
              type="comment"
              id={@c.id}
              likes={@c.likes_count}
              dislikes={@c.dislikes_count}
              mine={@c.my_reaction}
              size="sm"
            />
            <button
              type="button"
              class="foot-act"
              phx-click="reply-open"
              phx-value-id={@c.id}
              phx-target={@myself}
            ><.ico name="reply" class="icon-14" /> Reply</button>
          </div>
          <form
            :if={@replying_to == @c.id}
            class="composer2"
            style="margin-top:8px"
            phx-submit="reply"
            phx-target={@myself}
            id={"reply-#{@c.id}"}
            phx-hook="Composer"
            data-enter-sends
          >
            <input type="hidden" name="parent_id" value={@c.id} />
            <div class="box">
              <textarea
                name="body"
                rows="1"
                placeholder={"Reply to #{@c.author.name}…"}
                maxlength="5000"
                phx-mounted={JS.focus()}
                aria-label="Reply"
              ></textarea>
              <span class="row gap6">
                <button
                  type="button"
                  class="btn btn-ghost"
                  style="height:28px"
                  phx-click="reply-cancel"
                  phx-target={@myself}
                >Cancel</button>
                <button class="btn btn-primary" style="height:28px">Reply</button>
              </span>
            </div>
          </form>
          <p :if={@replying_to == @c.id && @error} class="field-error">{@error}</p>
        </div>
      </div>
      <div :if={@c.replies != []} class="replies">
        <.cnode
          :for={r <- @c.replies}
          c={r}
          roles={@roles}
          myself={@myself}
          replying_to={@replying_to}
          error={@error}
          short_id={@short_id}
          max_depth={@max_depth}
        />
      </div>
      <div :if={@continue} style="margin-left:38px">
        <.link class="more-link" navigate={"/#{@short_id}/c/#{@c.id}"}><.ico
          name="reply"
          class="icon-12"
        /> Continue this thread →</.link>
      </div>
      <div :if={!@continue && @hidden_more > 0} style="margin-left:38px">
        <button
          type="button"
          class="more-link"
          phx-click="more"
          phx-value-id={@c.id}
          phx-target={@myself}
          style="background:none;border:0;cursor:pointer"
        >
          <.ico name="reply" class="icon-12" />
          Load {@hidden_more} more repl{if @hidden_more == 1, do: "y", else: "ies"}
        </button>
      </div>
    </div>
    """
  end
end
