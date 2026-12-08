defmodule OollWeb.UserLive.Confirmation do
  use OollWeb, :live_view

  alias Ooll.Accounts

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} shell={:bare} hide_botnav>
      <section class="card auth-card">
        <h1>
          <.ico name="check" class="icon-18" /> {if @user.confirmed_at,
            do: "Log in",
            else: "Confirm your email"}
        </h1>
        <p class="t-sm fg2 mt4">{@user.email}</p>

        <.form
          :if={!@user.confirmed_at}
          for={@form}
          id="confirmation_form"
          phx-submit="submit"
          action={~p"/users/log-in?_action=confirmed"}
          phx-trigger-action={@trigger_submit}
          class="fgrid"
          style="margin-top:16px"
        >
          <input type="hidden" name={@form[:token].name} value={@form[:token].value} />
          <input type="hidden" name={@form[:remember_me].name} value="true" />
          <.button variant="primary" size="lg" class="btn-block" phx-disable-with="Confirming…">Confirm my email</.button>
          <p class="t-xs muted">Didn't sign up for ooll.space? You can ignore this page.</p>
        </.form>

        <.form
          :if={@user.confirmed_at}
          for={@form}
          id="login_form"
          phx-submit="submit"
          action={~p"/users/log-in"}
          phx-trigger-action={@trigger_submit}
          class="fgrid"
          style="margin-top:16px"
        >
          <input type="hidden" name={@form[:token].name} value={@form[:token].value} />
          <%= if @current_scope do %>
            <.button variant="primary" size="lg" class="btn-block" phx-disable-with="Logging in…">Log in</.button>
          <% else %>
            <.button
              name={@form[:remember_me].name}
              value="true"
              variant="primary"
              size="lg"
              class="btn-block"
              phx-disable-with="Logging in…"
            >Keep me logged in on this device</.button>
            <.button variant="ghost" class="btn-block" phx-disable-with="Logging in…">Log me in only this time</.button>
          <% end %>
        </.form>
      </section>
    </Layouts.app>
    """
  end

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    if user = Accounts.get_user_by_magic_link_token(token) do
      form = to_form(%{"token" => token}, as: "user")

      {:ok, assign(socket, user: user, form: form, trigger_submit: false),
       temporary_assigns: [form: nil]}
    else
      {:ok,
       socket
       |> put_flash(:error, "Magic link is invalid or it has expired.")
       |> push_navigate(to: ~p"/users/log-in")}
    end
  end

  @impl true
  def handle_event("submit", %{"user" => params}, socket) do
    {:noreply, assign(socket, form: to_form(params, as: "user"), trigger_submit: true)}
  end
end
