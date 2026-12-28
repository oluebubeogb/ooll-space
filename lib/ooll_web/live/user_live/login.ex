defmodule OollWeb.UserLive.Login do
  use OollWeb, :live_view

  alias Ooll.Accounts

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} shell={:bare} hide_botnav>
      <section class="card auth-card">
        <h1>
          <.ico name="lock" class="icon-18" /> {if @current_scope,
            do: "Confirm it's you",
            else: "Log in"}
        </h1>
        <p class="t-sm fg2 mt4">
          <%= if @current_scope do %>
            Log in again to change sensitive settings.
          <% else %>
            New here? <.link navigate={~p"/users/register"} class="semi">Create an account</.link>
          <% end %>
        </p>

        <div :if={local_mail_adapter?()} class="note-box mt12">
          Local mail adapter: sent emails show up at <.link href="/dev/mailbox" class="semi">/dev/mailbox</.link>.
        </div>

        <div :if={@providers != [] && !@current_scope} class="fgrid" style="margin-top:16px">
          <.link :for={p <- @providers} href={~p"/auth/#{p}"} class="btn btn-ghost btn-lg btn-block">
            <.ico name={if p == "github", do: "gh", else: "globe"} class="icon-14" />
            Continue with {String.capitalize(p)}
          </.link>
          <div class="divider">or</div>
        </div>

        <.form
          :let={f}
          for={@form}
          id="login_form_password"
          action={~p"/users/log-in"}
          phx-submit="submit_password"
          phx-trigger-action={@trigger_submit}
          class="fgrid"
          style="margin-top:16px"
        >
          <.input
            readonly={!!@current_scope}
            field={f[:email]}
            type="text"
            label="Email or username"
            icon="inbox"
            autocomplete="username"
            spellcheck="false"
            required
            phx-mounted={JS.focus()}
          />
          <.input
            field={@form[:password]}
            type="password"
            label="Password"
            icon="lock"
            autocomplete="current-password"
            spellcheck="false"
          />
          <label class="checkrow t-sm"><input
            type="checkbox"
            name={@form[:remember_me].name}
            value="true"
            checked
          /> Keep me logged in</label>
          <.button variant="primary" size="lg" class="btn-block" phx-disable-with="Logging in…">Log in</.button>
        </.form>

        <div class="divider">or get a link</div>

        <.form
          :let={f}
          for={@form}
          id="login_form_magic"
          action={~p"/users/log-in"}
          phx-submit="submit_magic"
          class="row gap8"
        >
          <input
            type="text"
            name={f[:email].name}
            value={f[:email].value}
            class="input"
            placeholder="you@example.com or username"
            aria-label="Email or username for a login link"
            required
            readonly={!!@current_scope}
            style="flex:1"
          />
          <.button variant="ghost">Email me a link</.button>
        </.form>
      </section>
      <p class="t-xs muted" style="margin-top:14px;text-align:center">
        By continuing, you agree to the <.link href={~p"/terms"} class="link">Terms of Service</.link>
        and the <.link href={~p"/privacy"} class="link">Privacy Policy</.link>.
      </p>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    email =
      Phoenix.Flash.get(socket.assigns.flash, :email) ||
        get_in(socket.assigns, [:current_scope, Access.key(:user), Access.key(:email)])

    form = to_form(%{"email" => email}, as: "user")

    {:ok,
     assign(socket,
       form: form,
       trigger_submit: false,
       page_title: "Log in",
       providers: OollWeb.OAuthController.enabled_providers()
     )}
  end

  @impl true
  def handle_event("submit_password", _params, socket) do
    {:noreply, assign(socket, :trigger_submit, true)}
  end

  def handle_event("submit_magic", %{"user" => %{"email" => email}}, socket) do
    with :ok <- Ooll.RateLimit.check(:auth, "magic:" <> String.downcase(email)),
         %{} = user <- Accounts.get_user_by_login(email) do
      Accounts.deliver_login_instructions(user, &url(~p"/users/log-in/#{&1}"))
    end

    {:noreply,
     socket
     |> put_flash(:info, "If your email is registered, a login link is on its way.")
     |> push_navigate(to: ~p"/users/log-in")}
  end

  defp local_mail_adapter? do
    Application.get_env(:ooll, Ooll.Mailer)[:adapter] == Swoosh.Adapters.Local
  end
end
