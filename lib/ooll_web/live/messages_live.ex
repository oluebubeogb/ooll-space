defmodule OollWeb.MessagesLive do
  @moduledoc "Direct messages: conversation list, real-time chat, read state, shared inputs."
  use OollWeb, :live_view

  alias Ooll.{Messages, Accounts, Spaces, RateLimit}
  alias OollWeb.{LiveHooks, Presence}

  @impl true
  def mount(_params, _session, socket) do
    user = LiveHooks.current_user(socket)
    if connected?(socket), do: Presence.track(self(), "presence:users", to_string(user.id), %{})

    {:ok,
     socket
     |> assign(
       page_title: "Messages",
       conv: nil,
       filter: "",
       other_typing: false,
       new_q: "",
       new_results: []
     )
     |> load_convos()}
  end

  defp load_convos(socket) do
    assign(socket, convos: Messages.list_conversations(LiveHooks.current_user(socket)))
  end

  @impl true
  def handle_params(%{"username" => username}, _url, socket) do
    me = LiveHooks.current_user(socket)

    case Accounts.get_user_by_username(username) do
      nil ->
        raise OollWeb.NotFound

      %{id: id} when id == me.id ->
        {:noreply, push_navigate(socket, to: ~p"/messages")}

      other ->
        {:ok, conv} = Messages.get_or_create_conversation(me, other)
        {:noreply, push_patch(socket, to: ~p"/messages/#{conv.id}", replace: true)}
    end
  end

  def handle_params(%{"id" => id}, _url, socket) do
    me = LiveHooks.current_user(socket)
    conv = Messages.get_conversation(id, me) || raise OollWeb.NotFound
    old = socket.assigns.conv

    if connected?(socket) do
      if old, do: Phoenix.PubSub.unsubscribe(Ooll.PubSub, Messages.topic(old.id))
      Phoenix.PubSub.subscribe(Ooll.PubSub, Messages.topic(conv.id))
      Messages.mark_read(conv, me)
    end

    {msgs, more} = Messages.list_messages(conv.id)
    other = conv.other

    {:noreply,
     socket
     |> assign(
       conv: conv,
       page_title: other.name,
       more: more,
       oldest: msgs |> List.first() |> then(&(&1 && &1.id)),
       other_typing: false,
       new_q: "",
       new_results: [],
       shared: shared(msgs),
       other_stats: other,
       common: common_spaces(me, other),
       other_projects: Ooll.Projects.projects_built_by(other) |> Enum.take(2)
     )
     |> stream(:messages, msgs, reset: true)
     |> LiveHooks.track("input", for(m <- msgs, m.shared_input_id, do: m.shared_input_id))}
  end

  def handle_params(_params, _url, socket) do
    {:noreply, assign(socket, conv: nil, page_title: "Messages")}
  end

  defp shared(msgs) do
    msgs
    |> Enum.filter(& &1.shared_input)
    |> Enum.map(& &1.shared_input)
    |> Enum.uniq_by(& &1.id)
    |> Enum.reverse()
  end

  defp common_spaces(me, other) do
    mine = Spaces.list_for_user(me)
    theirs = other |> Spaces.list_for_user() |> MapSet.new(& &1.id)
    Enum.filter(mine, &MapSet.member?(theirs, &1.id))
  end

  defp online?(user_id), do: Presence.get_by_key("presence:users", to_string(user_id)) != []

  @impl true
  def handle_event("send", %{"body" => body}, socket) do
    me = LiveHooks.current_user(socket)

    with :ok <- RateLimit.check(:post, me.id),
         {:ok, _} <- Messages.send_message(socket.assigns.conv, me, body) do
      {:noreply, push_event(socket, "composer:reset", %{id: "dm-composer"})}
    else
      {:error, :rate_limited} ->
        {:noreply, put_flash(socket, :error, "You're sending fast. Wait a few seconds.")}

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event("typing", _, socket) do
    if socket.assigns.conv do
      Phoenix.PubSub.broadcast_from(
        Ooll.PubSub,
        self(),
        Messages.topic(socket.assigns.conv.id),
        {:typing, LiveHooks.current_user(socket).id}
      )
    end

    {:noreply, socket}
  end

  def handle_event("filter", %{"q" => q}, socket),
    do: {:noreply, assign(socket, filter: String.downcase(String.trim(q)))}

  def handle_event("new_search", %{"q" => q}, socket) do
    {:noreply, assign(socket, new_q: q, new_results: suggest_users(socket, q))}
  end

  def handle_event("new_submit", %{"q" => q}, socket) do
    case suggest_users(socket, q) do
      [u | _] -> {:noreply, push_navigate(socket, to: ~p"/messages/to/#{u.username}")}
      [] -> {:noreply, assign(socket, new_q: q, new_results: [])}
    end
  end

  def handle_event("load-older", _, socket) do
    if socket.assigns.more and socket.assigns.oldest do
      {msgs, more} = Messages.list_messages(socket.assigns.conv.id, socket.assigns.oldest)

      {:reply, %{},
       socket
       |> assign(more: more, oldest: (List.first(msgs) || %{id: socket.assigns.oldest}).id)
       |> stream(:messages, Enum.reverse(msgs), at: 0)}
    else
      {:reply, %{}, socket}
    end
  end

  @impl true
  def handle_info({:new_dm, msg}, socket) do
    me = LiveHooks.current_user(socket)
    if msg.sender_id != me.id, do: Messages.mark_read(socket.assigns.conv, me)

    {:noreply,
     socket
     |> assign(other_typing: false)
     |> update(:shared, fn s ->
       if msg.shared_input, do: Enum.uniq_by([msg.shared_input | s], & &1.id), else: s
     end)
     |> LiveHooks.track("input", List.wrap(msg.shared_input_id))
     |> stream_insert(:messages, msg)}
  end

  def handle_info({:typing, uid}, socket) do
    if socket.assigns.conv && uid == socket.assigns.conv.other.id do
      Process.send_after(self(), :typing_done, 3500)
      {:noreply, assign(socket, other_typing: true)}
    else
      {:noreply, socket}
    end
  end

  def handle_info(:typing_done, socket), do: {:noreply, assign(socket, other_typing: false)}
  def handle_info({:read, _uid}, socket), do: {:noreply, socket}
  def handle_info({:inbox, _}, socket), do: {:noreply, load_convos(socket)}
  def handle_info(_, socket), do: {:noreply, socket}

  defp suggest_users(socket, q) do
    me = LiveHooks.current_user(socket)
    term = q |> to_string() |> String.trim() |> String.trim_leading("@") |> String.trim()

    if String.length(term) < 1 do
      []
    else
      Accounts.search_users(term, 8) |> Enum.reject(&(&1.id == me.id)) |> Enum.take(6)
    end
  end

  defp visible(convos, ""), do: convos

  defp visible(convos, q) do
    Enum.filter(convos, fn c ->
      String.contains?(String.downcase(c.other.name || ""), q) or
        String.contains?(String.downcase(c.other.username), q) or
        String.contains?(String.downcase(c.last_message_preview || ""), q)
    end)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={@current_scope}
      nav={@nav}
      active="messages"
      shell={:dm}
      side_class={["dm-side", @conv && "has-conv"]}
      main_class={["dm-main", !@conv && "no-conv"]}
      hide_botnav={@conv != nil}
    >
      <:side>
        <div class="panel dm-list">
          <div class="rail-head" style="padding:2px 4px 8px">
            <.hlabel icon="message">Messages</.hlabel>
          </div>
          <form
            phx-change="new_search"
            phx-submit="new_submit"
            class="search"
            style="max-width:none;margin:0 0 8px;height:34px"
            autocomplete="off"
          >
            <.ico name="plus" class="icon-14" /><input
              type="text"
              name="q"
              value={@new_q}
              placeholder="New chat: name or @username"
              aria-label="Start a new chat"
              phx-debounce="200"
              autocomplete="off"
            />
          </form>
          <div :if={@new_q != ""} class="dm-suggest">
            <.link
              :for={u <- @new_results}
              navigate={~p"/messages/to/#{u.username}"}
              class="dm-suggest-item"
            >
              <.av user={u} size="av-sm" />
              <div style="min-width:0">
                <div class="semi" style="display:flex;align-items:center;font-size:13px">
                  {u.name}<.vb kind={user_badge(u)} />
                </div>
                <div class="t-xs muted">@{u.username}</div>
              </div>
            </.link>
            <div :if={@new_results == []} class="dm-suggest-empty">No user matches that name.</div>
          </div>
          <form
            phx-change="filter"
            class="search"
            style="max-width:none;margin:0 0 8px;height:34px"
            onsubmit="return false"
          >
            <.ico name="search" class="icon-14" /><input
              type="search"
              name="q"
              value={@filter}
              placeholder="Search messages"
              aria-label="Search messages"
            />
          </form>
          <.link
            :for={c <- visible(@convos, @filter)}
            patch={~p"/messages/#{c.id}"}
            class={["convo", @conv && @conv.id == c.id && "active"]}
          >
            <.av user={c.other} />
            <div style="min-width:0">
              <div class="cn">{c.other.name}<.vb kind={user_badge(c.other)} /></div><div class="cs">
                {c.last_message_preview}
              </div>
            </div>
            <span class="ct">{ago(c.last_message_at)}</span>
            <span :if={c.unread > 0} class="unread-dot"></span>
          </.link>
          <div :if={@convos == []} class="empty t-sm">
            No conversations yet. Type a name above to start a chat.
          </div>
        </div>
      </:side>

      <%= if @conv do %>
        <section class="panel chat">
          <div class="chat-head">
            <div class="row gap10" style="min-width:0">
              <.link patch={~p"/messages"} class="btn-icon show-m" aria-label="Back"><.ico name="back" /></.link>
              <.link navigate={~p"/u/#{@conv.other.username}"}><.av user={@conv.other} size="av-md" /></.link>
              <div style="min-width:0">
                <div class="h-label" style="font-size:15px">
                  <span>{@conv.other.name}</span><.vb kind={user_badge(@conv.other)} />
                </div>
                <div class="t-xs muted" style="margin-top:2px">
                  <%= if p = List.first(@other_projects) do %>
                    owner of
                    <.link class="plink" navigate={~p"/p/#{p.slug}"} style="font-size:12px">{p.title}</.link>
                    ·
                  <% end %>
                  {if online?(@conv.other.id), do: "online", else: "@#{@conv.other.username}"}
                </div>
              </div>
            </div>
            <div class="row gap8">
              <.link
                :if={p = List.first(@other_projects)}
                navigate={~p"/p/#{p.slug}?join=1"}
                class="btn btn-ghost hide-m"
              ><.ico name="fork" class="icon-14" /> Collaborate</.link>
            </div>
          </div>
          <div id="dm-body" class="chat-body" phx-hook="Chat" data-more={to_string(@more)}>
            <div :if={!@more} class="time-sep">
              Start of your conversation with {@conv.other.name}
            </div>
            <div id="dm-messages" phx-update="stream">
              <div
                :for={{dom_id, m} <- @streams.messages}
                id={dom_id}
                class={["msgrow", m.sender_id == @current_scope.user.id && "me"]}
              >
                <.av :if={m.sender_id != @current_scope.user.id} user={m.sender} size="av-sm" />
                <div class={[
                  "bubble",
                  if(m.sender_id == @current_scope.user.id, do: "me", else: "you")
                ]}>
                  <span :if={m.body != ""}>{linkify(m.body)}</span>
                  <.embed :if={m.shared_input} input={m.shared_input} compact />
                  <time
                    class="b-time"
                    id={"t-#{dom_id}"}
                    phx-hook="LocalTime"
                    datetime={DateTime.to_iso8601(m.inserted_at)}
                  >{gmt1(m.inserted_at, "%H:%M")}</time>
                </div>
              </div>
            </div>
            <div :if={@other_typing} class="msgrow">
              <.av user={@conv.other} size="av-sm" /><div class="bubble you" style="padding:11px 14px">
                <span class="typing"><i></i><i></i><i></i></span>
              </div>
            </div>
          </div>
          <form
            id="dm-composer"
            class="composer-bar"
            phx-submit="send"
            phx-hook="Composer"
            data-enter-sends
          >
            <div class="box" style="padding:0">
              <textarea
                name="body"
                rows="1"
                maxlength="4000"
                placeholder="Write a message, or paste an ooll.space link…"
                phx-keydown="typing"
                phx-throttle="2500"
                aria-label="Message"
              ></textarea>
            </div>
            <button class="send" aria-label="Send"><.ico name="send" class="icon-14" /></button>
          </form>
        </section>
      <% else %>
        <section class="panel chat dm-empty">
          <div class="empty">
            <.ico name="message" class="icon-18" />
            <p class="semi mt8">Your messages</p>
            <p class="t-sm fg2">
              Pick a conversation, or type a name in New chat to start one. Paste an ooll.space link to share an input.
            </p>
          </div>
        </section>
      <% end %>

      <:rail>
        <%= if @conv do %>
          <section class="card rail-card">
            <div class="rail-head">
              <.hlabel icon="user">About {@conv.other.name |> String.split(" ") |> hd()}</.hlabel>
            </div>
            <.link
              navigate={~p"/u/#{@conv.other.username}"}
              class="row gap10"
              style="margin-bottom:10px"
            >
              <.av user={@conv.other} size="av-lg" />
              <div>
                <div style="font-size:15px;font-weight:600;display:flex;align-items:center">
                  {@conv.other.name}<.vb kind={user_badge(@conv.other)} />
                </div><div class="t-xs muted">
                  @{@conv.other.username}{if @conv.other.location, do: " · #{@conv.other.location}"}
                </div>
              </div>
            </.link>
            <div class="big-counts" style="margin-top:6px;padding-top:12px">
              <div class="bc">
                <div class="n">{num(@conv.other.inputs_count)}</div><div class="l">Inputs</div>
              </div>
              <div class="bc">
                <div class="n">{num(@conv.other.threads_count)}</div><div class="l">Threads</div>
              </div>
            </div>
          </section>
          <section :if={@shared != []} class="card rail-card">
            <div class="rail-head">
              <.hlabel icon="layers">Shared in this chat</.hlabel><span class="mono muted">{length(
                @shared
              )}</span>
            </div>
            <.link :for={i <- @shared} navigate={"/" <> i.short_id} class="rail-link">
              <div>
                <div class="t">{i.title}</div><div class="s">
                  <span class="hash">{i.short_id}</span> · {i.project.title}
                </div>
              </div>
            </.link>
          </section>
          <section :if={@common != []} class="card rail-card">
            <div class="rail-head">
              <.hlabel icon="spaces">Spaces in common</.hlabel><span class="mono muted">{length(
                @common
              )}</span>
            </div>
            <.link :for={s <- @common} navigate={~p"/s/#{s.slug}"} class="rail-link">
              <.pj_av name={s.name} color={s.avatar_color} />
              <div>
                <div class="t">{s.name}<.vb :if={s.verified} kind="org" /></div><div class="s">
                  {num(s.members_count)} members
                </div>
              </div>
            </.link>
          </section>
        <% end %>
      </:rail>
    </Layouts.app>
    """
  end
end
