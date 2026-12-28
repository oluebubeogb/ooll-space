defmodule OollWeb.UserLive.Registration do
  use OollWeb, :live_view

  alias Ooll.Accounts
  alias Ooll.Accounts.User

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} shell={:bare} hide_botnav>
      <section class="card auth-card">
        <h1><.ico name="userplus" class="icon-18" /> Join ooll.space</h1>
        <p class="t-sm fg2 mt4">
          Show what you're building, one input at a time. Already have an account?
          <.link navigate={~p"/users/log-in"} class="semi">Log in</.link>
        </p>

        <%= if @signup_open do %>
          <div :if={@providers != []} class="fgrid" style="margin-top:16px">
            <.link :for={p <- @providers} href={~p"/auth/#{p}"} class="btn btn-ghost btn-lg btn-block">
              <.ico name={if p == "github", do: "gh", else: "globe"} class="icon-14" />
              Continue with {String.capitalize(p)}
            </.link>
            <div class="divider">or with email</div>
          </div>

          <.form
            for={@form}
            id="registration_form"
            phx-submit="save"
            phx-change="validate"
            class="fgrid"
            style="margin-top:16px"
          >
            <.input
              field={@form[:name]}
              label="Full name"
              icon="user"
              autocomplete="name"
              placeholder="Tunde Bakare"
              required
              phx-mounted={JS.focus()}
            />
            <.input
              field={@form[:username]}
              label="Username"
              icon="hash"
              autocomplete="username"
              placeholder="tunde"
              help="Your profile lives at ooll.space/u/username"
              required
            />
            <.input
              field={@form[:email]}
              type="email"
              label="Email"
              icon="inbox"
              autocomplete="email"
              spellcheck="false"
              required
            />
            <.input
              field={@form[:password]}
              type="password"
              label="Password"
              icon="lock"
              autocomplete="new-password"
              help="At least 10 characters."
              required
            />
            <.button
              variant="primary"
              size="lg"
              class="btn-block"
              phx-disable-with="Creating account…"
            >Create account</.button>
            <p class="t-xs muted">We'll email you a link to confirm your address.</p>
          </.form>
        <% else %>
          <p class="t-sm mt12">Sign-ups are invite-only right now.</p>
        <% end %>
      </section>
      <p class="t-xs muted" style="margin-top:14px;text-align:center">
        By joining, you agree to the <.link href={~p"/terms"} class="link">Terms of Service</.link>
        and the <.link href={~p"/privacy"} class="link">Privacy Policy</.link>.
      </p>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, %{assigns: %{current_scope: %{user: user}}} = socket)
      when not is_nil(user) do
    {:ok, redirect(socket, to: OollWeb.UserAuth.signed_in_path(socket))}
  end

  def mount(_params, _session, socket) do
    changeset = Accounts.change_user_registration(%User{})

    {:ok,
     socket
     |> assign(
       page_title: "Join",
       providers: OollWeb.OAuthController.enabled_providers(),
       signup_open: Application.get_env(:ooll, :app)[:public_signup] != false
     )
     |> assign_form(changeset), temporary_assigns: [form: nil]}
  end

  @impl true
  def handle_event("save", %{"user" => user_params}, socket) do
    if socket.assigns.signup_open do
      case Accounts.register_user(user_params) do
        {:ok, user} ->
          {:ok, _} = Accounts.deliver_login_instructions(user, &url(~p"/users/log-in/#{&1}"))

          {:noreply,
           socket
           |> put_flash(:info, "Almost there. We sent a confirmation link to #{user.email}.")
           |> push_navigate(to: ~p"/users/log-in")}

        {:error, %Ecto.Changeset{} = changeset} ->
          {:noreply, assign_form(socket, changeset)}
      end
    else
      {:noreply, socket}
    end
  end

  def handle_event("validate", %{"user" => user_params}, socket) do
    changeset =
      Accounts.change_user_registration(%User{}, user_params,
        validate_unique: false,
        hash_password: false
      )

    {:noreply, assign_form(socket, Map.put(changeset, :action, :validate))}
  end

  defp assign_form(socket, %Ecto.Changeset{} = changeset) do
    assign(socket, form: to_form(changeset, as: "user"))
  end
end
