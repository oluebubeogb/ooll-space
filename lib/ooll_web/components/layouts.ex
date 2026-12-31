defmodule OollWeb.Layouts do
  @moduledoc """
  App shells matching the mockups:
    * `:feed`  - sidenav | main | rail      (home, genres, trending…)
    * `:two`   - main | rail                (project page, input page)
    * `:space` - sidenav | side | chat | rail
    * `:dm`    - sidenav | side | chat | rail
    * `:page`  - sidenav | main (wide pages: discover, admin, settings)
    * `:bare`  - centered (auth)
  """
  use OollWeb, :html

  embed_templates "layouts/*"

  attr :flash, :map, required: true
  attr :current_scope, :map, default: nil
  attr :nav, :map, default: %{}
  attr :shell, :atom, default: :feed
  attr :active, :string, default: nil
  attr :main_class, :any, default: nil
  attr :side_class, :any, default: nil
  attr :hide_botnav, :boolean, default: false
  slot :inner_block, required: true
  slot :rail
  slot :side

  def app(assigns) do
    assigns = assign(assigns, :user, assigns.current_scope && assigns.current_scope.user)

    ~H"""
    <div id="meeting-ringer" phx-hook="MeetingRinger" hidden></div>
    <.topbar user={@user} nav={@nav} shell={@shell} />
    <%= case @shell do %>
      <% :feed -> %>
        <div class="shell">
          <div class="sticky-col sidenav-col">
            <div class="sidenav-shell">
              <.sidenav active={@active} nav={@nav} user={@user} />
              <button
                type="button"
                class="nav-collapse-btn"
                data-nav-toggle
                aria-label="Collapse or expand menu"
                title="Collapse or expand menu"
              >
                <.ico name="chevleft" />
              </button>
            </div>
          </div>
          <main class={@main_class} id="main">{render_slot(@inner_block)}</main>
          <aside :if={@rail != []} class="rail sticky-col">{render_slot(@rail)}</aside>
        </div>
      <% :two -> %>
        <div class="shell-2">
          <main class={@main_class} id="main">{render_slot(@inner_block)}</main>
          <aside :if={@rail != []} class="rail sticky-col">{render_slot(@rail)}</aside>
        </div>
      <% :page -> %>
        <div class="shell shell-page">
          <div class="sticky-col sidenav-col">
            <div class="sidenav-shell">
              <.sidenav active={@active} nav={@nav} user={@user} />
              <button
                type="button"
                class="nav-collapse-btn"
                data-nav-toggle
                aria-label="Collapse or expand menu"
                title="Collapse or expand menu"
              >
                <.ico name="chevleft" />
              </button>
            </div>
          </div>
          <main class={@main_class} id="main">{render_slot(@inner_block)}</main>
        </div>
      <% shell when shell in [:space, :dm] -> %>
        <div class={if shell == :space, do: "shell-sp", else: "shell-dm"}>
          <div class="sticky-col sidenav-col">
            <div class="sidenav-shell">
              <.sidenav active={@active} nav={@nav} user={@user} />
              <button
                type="button"
                class="nav-collapse-btn"
                data-nav-toggle
                aria-label="Collapse or expand menu"
                title="Collapse or expand menu"
              >
                <.ico name="chevleft" />
              </button>
            </div>
          </div>
          <aside class={["sticky-col", @side_class]}>{render_slot(@side)}</aside>
          <main class={@main_class} id="main">{render_slot(@inner_block)}</main>
          <aside :if={@rail != []} class="rail sticky-col">{render_slot(@rail)}</aside>
        </div>
      <% :wide -> %>
        <main class={@main_class} id="main">{render_slot(@inner_block)}</main>
      <% :bare -> %>
        <main class="auth-wrap" id="main">{render_slot(@inner_block)}</main>
    <% end %>
    <.botnav :if={!@hide_botnav} active={@active} nav={@nav} user={@user} />
    <.flash_group flash={@flash} />
    """
  end

  attr :user, :any, default: nil
  attr :nav, :map, default: %{}
  attr :shell, :atom, default: :feed

  def topbar(assigns) do
    ~H"""
    <header class="topbar">
      <div class={["topbar-inner", topbar_width(@shell)]}>
        <.link class="logo" navigate={~p"/"} aria-label="ooll.space home">
          <svg class="logo-mark" viewBox="0 0 593 301" fill="currentColor" aria-hidden="true">
            <path
              fill-rule="evenodd"
              d="M 153.00 5.00 A 149.00 146.00 0 1 1 153.00 297.00 A 149.00 146.00 0 1 1 153.00 5.00 Z M 153.00 11.00 A 109.00 140.00 0 1 0 153.00 291.00 A 109.00 140.00 0 1 0 153.00 11.00 Z"
            />
            <path
              fill-rule="evenodd"
              d="M 300.00 5.00 A 149.00 146.00 0 1 1 300.00 297.00 A 149.00 146.00 0 1 1 300.00 5.00 Z M 300.00 11.00 A 109.00 140.00 0 1 0 300.00 291.00 A 109.00 140.00 0 1 0 300.00 11.00 Z"
            />
            <rect x="487.00" y="4.00" width="32.00" height="293.00" rx="16.00" />
            <rect x="557.00" y="4.00" width="32.00" height="293.00" rx="16.00" />
          </svg>
          <span class="logo-space">.space</span>
        </.link>
        <.live_component module={OollWeb.SearchComponent} id="global-search-box" />
        <div class="top-actions">
          <button type="button" class="btn-icon only-mobile" aria-label="Search" data-search-open><.ico name="search" /></button>
          <button
            type="button"
            class="btn-icon theme-toggle only-desktop"
            aria-label="Toggle dark mode"
            data-theme-toggle
          >
            <.ico name="moon" class="icon moon" /><.ico name="sun" class="icon sun" />
          </button>
          <%= if @user do %>
            <.link navigate={~p"/new"} class="btn btn-primary only-desktop"><.ico
              name="plus"
              class="icon-14"
            /> New input</.link>
            <.link
              navigate={~p"/notifications"}
              class="btn-icon icon-btn-bell"
              aria-label="Notifications"
            >
              <.ico name="bell" /><span :if={(@nav[:notifications] || 0) > 0} class="badge-dot"></span>
            </.link>
            <div class="rel only-desktop">
              <button
                type="button"
                class="avatar-btn"
                aria-label="Account menu"
                phx-click={JS.toggle(to: "#account-menu")}
                style="border:0;background:transparent;cursor:pointer;padding:0"
              >
                <.av user={@user} size="av-md" />
              </button>
              <div
                id="account-menu"
                class="menu"
                style="display:none"
                phx-click-away={JS.hide(to: "#account-menu")}
              >
                <div class="who">
                  <div class="semi" style="display:flex;align-items:center">
                    {@user.name}<.vb kind={user_badge(@user)} />
                  </div>
                  <div class="t-xs muted mono">@{@user.username}</div>
                </div>
                <hr />
                <.link navigate={~p"/u/#{@user.username}"}><.ico name="user" class="icon-14" />
                Profile</.link>
                <.link navigate={~p"/developer-valuation"}><.ico name="chart" class="icon-14" />
                Valuation</.link>
                <.link navigate={~p"/projects/new"}><.ico name="package" class="icon-14" />
                New project</.link>
                <.link navigate={~p"/teams"}><.ico name="briefcase" class="icon-14" /> Teams</.link>
                <.link
                  :if={@user.is_investor or @user.is_admin}
                  navigate={~p"/discover?tab=watchlist"}
                ><.ico
                  name="star"
                  class="icon-14"
                /> Watchlist</.link>
                <.link navigate={~p"/users/settings"}><.ico name="settings" class="icon-14" />
                Settings</.link>
                <.link :if={@user.is_admin} navigate={~p"/admin"}><.ico name="shield" class="icon-14" />
                Admin</.link>
                <hr />
                <.link href={~p"/users/log-out"} method="delete"><.ico name="logout" class="icon-14" />
                Log out</.link>
              </div>
            </div>
          <% else %>
            <.link navigate={~p"/users/log-in"} class="btn btn-ghost">Log in</.link>
            <.link navigate={~p"/users/register"} class="btn btn-primary only-desktop">Join</.link>
          <% end %>
        </div>
      </div>
    </header>
    """
  end

  attr :active, :string, default: nil
  attr :nav, :map, default: %{}
  attr :user, :any, default: nil

  def sidenav(assigns) do
    ~H"""
    <nav class="sidenav" aria-label="Main">
      <div class="nav-section"><.ico name="layout" class="icon-14" /><span class="nav-text">Browse</span></div>
      <.nav_link to={~p"/"} icon="home" label="For you" active={@active == "home"} />
      <.nav_link
        to={~p"/trending"}
        icon="flame"
        label="Trending"
        active={@active == "trending"}
        count={@nav[:trending]}
      />
      <.nav_link to={~p"/genres"} icon="grid" label="Genres" active={@active == "genres"} />
      <.nav_link to={~p"/discover"} icon="compass" label="Discover" active={@active == "discover"} />
      <.nav_link
        to={~p"/valuation"}
        icon="chart"
        label="Valuation"
        active={@active == "valuation"}
      />
      <div class="nav-section"><.ico name="users" class="icon-14" /><span class="nav-text">Connect</span></div>
      <.nav_link
        to={~p"/spaces"}
        icon="spaces"
        label="Spaces"
        active={@active == "spaces"}
        count={@nav[:spaces]}
      />
      <.nav_link
        to={~p"/messages"}
        icon="message"
        label="Messages"
        active={@active == "messages"}
        badge={@nav[:dms]}
      />
      <.nav_link to={~p"/saved"} icon="bookmark" label="Saved" active={@active == "saved"} />
      <.nav_link to={~p"/teams"} icon="briefcase" label="Teams" active={@active == "teams"} />
      <div class="nav-section"><.ico name="user" class="icon-14" /><span class="nav-text">You</span></div>
      <.nav_link
        :if={@user}
        to={~p"/u/#{@user.username}"}
        icon="user"
        label="Profile"
        active={@active == "profile"}
      />
      <.nav_link :if={!@user} to={~p"/users/log-in"} icon="user" label="Log in" active={false} />
      <.nav_link
        :if={@user && @user.is_admin}
        to={~p"/admin"}
        icon="shield"
        label="Admin"
        active={@active == "admin"}
      />
      <div class="nav-section"><span class="nav-text">Legal</span></div>
      <.nav_link to={~p"/terms"} icon="note" label="Terms" active={@active == "terms"} />
      <.nav_link to={~p"/privacy"} icon="shield" label="Privacy" active={@active == "privacy"} />
    </nav>
    """
  end

  attr :to, :string, required: true
  attr :icon, :string, required: true
  attr :label, :string, required: true
  attr :active, :boolean, default: false
  attr :count, :any, default: nil
  attr :badge, :any, default: nil

  defp nav_link(assigns) do
    ~H"""
    <.link
      navigate={@to}
      class={@active && "active"}
      aria-current={@active && "page"}
      aria-label={@label}
      title={@label}
    >
      <.ico name={@icon} />
      <span class="nav-text">{@label}</span>
      <span :if={@count && @count > 0} class="nav-count">{@count}</span>
      <span :if={@badge && @badge > 0} class="nav-badge">{@badge}</span>
    </.link>
    """
  end

  attr :active, :string, default: nil
  attr :nav, :map, default: %{}
  attr :user, :any, default: nil

  def botnav(assigns) do
    ~H"""
    <nav class="botnav" aria-label="Main">
      <.link navigate={~p"/"} class={@active in ["home", "trending"] && "active"} aria-label="Home"><.ico
        name="home"
        class="icon-18"
      /></.link>
      <.link navigate={~p"/spaces"} class={@active == "spaces" && "active"} aria-label="Spaces"><.ico
        name="spaces"
        class="icon-18"
      /></.link>
      <.link navigate={~p"/new"} aria-label="New input"><span class="ship-plus"><.ico
        name="plus"
        class="icon-18"
      /></span></.link>
      <.link navigate={~p"/messages"} class={@active == "messages" && "active"} aria-label="Messages">
        <.ico name="message" class="icon-18" /><span :if={(@nav[:dms] || 0) > 0} class="pip"></span>
      </.link>
      <.link
        navigate={if @user, do: ~p"/u/#{@user.username}", else: ~p"/users/log-in"}
        class={@active == "profile" && "active"}
        aria-label="You"
      >
        <.ico name="user" class="icon-18" />
      </.link>
    </nav>
    """
  end

  attr :flash, :map, required: true
  attr :id, :string, default: "flash-group"

  def flash_group(assigns) do
    ~H"""
    <div id={@id} class="toasts" aria-live="polite">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />
      <.flash
        id="client-error"
        kind={:error}
        inline
        title="You're offline"
        phx-disconnected={
          show(".phx-client-error #client-error")
          |> JS.remove_attribute("hidden", to: ".phx-client-error #client-error")
        }
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        Reconnecting…
      </.flash>
      <.flash
        id="server-error"
        kind={:error}
        inline
        title="Something went wrong"
        phx-disconnected={
          show(".phx-server-error #server-error")
          |> JS.remove_attribute("hidden", to: ".phx-server-error #server-error")
        }
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        Reconnecting…
      </.flash>
    </div>
    """
  end

  defp topbar_width(:two), do: "topbar-w-two"
  defp topbar_width(shell) when shell in [:space, :dm], do: "topbar-w-space"
  defp topbar_width(:wide), do: "topbar-w-invest"
  defp topbar_width(_), do: nil
end
