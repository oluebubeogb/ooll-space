defmodule OollWeb.UserLive.Settings do
  use OollWeb, :live_view

  alias Ooll.Accounts

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={@current_scope}
      nav={@nav}
      shell={:page}
      active="settings"
    >
      <div class="page-narrow">
        <.header icon="settings">
          Settings<:subtitle>Your profile, notifications, email and password.</:subtitle>
        </.header>

        <section class="card form-card" style="padding:20px">
          <div class="rail-head">
            <.hlabel icon="user">Profile</.hlabel><.link
              navigate={~p"/u/#{@current_scope.user.username}"}
              class="t-xs semi"
            >View profile</.link>
          </div>
          <div class="row gap12" style="margin:6px 0 14px;align-items:center">
            <%= case @uploads.avatar.entries do %>
              <% [e | _] -> %>
                <div class="av av-lg" style="overflow:hidden;padding:0">
                  <.live_img_preview entry={e} style="width:100%;height:100%;object-fit:cover" />
                </div>
              <% _ -> %>
                <.av user={@current_scope.user} size="av-lg" />
            <% end %>
            <form
              id="avatar-form"
              phx-change="validate_avatar"
              phx-submit="save_avatar"
              class="row gap8"
              style="flex-wrap:wrap"
            >
              <label class="btn btn-soft"><.ico name="upload" class="icon-14" />
              Choose photo<.live_file_input upload={@uploads.avatar} class="sr-only" /></label>
              <button :if={@uploads.avatar.entries != []} class="btn btn-primary">Save photo</button>
              <span class="t-xs muted">Square works best. Location data is removed.</span>
              <p :for={err <- upload_errors(@uploads.avatar)} class="field-error">{inspect(err)}</p>
            </form>
          </div>
          <.form
            for={@profile_form}
            id="profile_form"
            phx-change="validate_profile"
            phx-submit="save_profile"
            class="fgrid"
          >
            <div class="fgrid two">
              <.input field={@profile_form[:name]} label="Name" icon="user" />
              <.input field={@profile_form[:username]} label="Username" icon="hash" />
            </div>
            <.input
              field={@profile_form[:headline]}
              label="Headline"
              icon="spark"
              placeholder="Building FITTapp, fitness for Nigerian gyms"
            />
            <.input field={@profile_form[:bio]} type="textarea" label="Bio" icon="info" rows="3" />
            <div class="fgrid two">
              <.input field={@profile_form[:location]} label="City" icon="pin" placeholder="Lagos" />
              <.input
                field={@profile_form[:country]}
                type="select"
                label="Country"
                icon="globe"
                prompt="Choose"
                options={Enum.map(countries(), fn {c, n} -> {n, c} end)}
              />
            </div>
            <div class="field">
              <label for="skills_text"><.ico name="tag" class="icon-14" />Skills</label>
              <input
                id="skills_text"
                name="profile[skills_text]"
                class="input"
                value={@skills_text}
                placeholder="Elixir, Product design, Growth"
              />
              <p class="help">Comma separated.</p>
            </div>
            <div class="field">
              <label for="roles_text"><.ico name="briefcase" class="icon-14" />Roles</label>
              <input
                id="roles_text"
                name="profile[roles_text]"
                class="input"
                value={@roles_text}
                placeholder="Founder, Android engineer"
              />
            </div>
            <div class="field">
              <label for="links_text"><.ico name="link" class="icon-14" />Links</label>
              <textarea
                id="links_text"
                name="profile[links_text]"
                class="textarea"
                rows="3"
                placeholder="https://github.com/you\nhttps://yoursite.com"
              >{@links_text}</textarea>
              <p class="help">One per line. They open in a new tab.</p>
            </div>
            <label class="checkrow t-sm">
              <input type="hidden" name="profile[email_notifications]" value="false" />
              <input
                type="checkbox"
                name="profile[email_notifications]"
                value="true"
                checked={
                  Phoenix.HTML.Form.normalize_value(
                    "checkbox",
                    @profile_form[:email_notifications].value
                  )
                }
              /> Email me about messages and join requests (at most every 15 minutes)
            </label>
            <div class="row" style="justify-content:flex-end">
              <.button variant="primary" phx-disable-with="Saving…">Save profile</.button>
            </div>
          </.form>
        </section>

        <section :if={@gh_owned} class="card form-card" style="padding:20px;margin-top:14px">
          <div class="rail-head">
            <.hlabel icon="gh">GitHub activity</.hlabel><span class={["tag", if(@gh_owned.automation_enabled, do: "tag-live", else: "tag-early")]}>{if @gh_owned.automation_enabled, do: "automated posts on", else: "automated posts off"}</span>
          </div>
          <p class="t-sm fg2" style="margin:8px 0">
            You claimed <b>@{@gh_owned.login}</b>. Automated GitHub entries are labelled and link to the source. You can stop them at any time. Old entries keep their source links.
          </p>
          <div class="row gap8" style="flex-wrap:wrap">
            <.link navigate={~p"/u/#{@gh_owned.login}"} class="btn btn-soft"><.ico
              name="user"
              class="icon-14"
            /> View profile</.link>
            <button type="button" class="btn btn-ghost" phx-click="toggle_gh_automation">
              <.ico name="gh" class="icon-14" /> {if @gh_owned.automation_enabled,
                do: "Turn off automated posts",
                else: "Turn on automated posts"}
            </button>
          </div>
          <p class="t-xs muted" style="margin-top:8px">
            Claiming proves you control the GitHub account. It does not add the verified check.
          </p>
        </section>

        <section class="card form-card" style="padding:20px;margin-top:14px">
          <div class="rail-head">
            <.hlabel icon="inbox">Email</.hlabel><span :if={!@sudo} class="t-xs muted">you'll be asked to log in again</span>
          </div>
          <.form
            for={@email_form}
            id="email_form"
            phx-submit="update_email"
            phx-change="validate_email"
            class="fgrid"
          >
            <.input
              field={@email_form[:email]}
              type="email"
              label="Email"
              icon="inbox"
              autocomplete="username"
              spellcheck="false"
              required
            />
            <div class="row" style="justify-content:flex-end">
              <.button variant="ghost" phx-disable-with="Changing…">Change email</.button>
            </div>
          </.form>
        </section>

        <section class="card form-card" style="padding:20px;margin-top:14px">
          <div class="rail-head">
            <.hlabel icon="lock">Password</.hlabel>
          </div>
          <.form
            for={@password_form}
            id="password_form"
            action={~p"/users/update-password"}
            method="post"
            phx-change="validate_password"
            phx-submit="update_password"
            phx-trigger-action={@trigger_submit}
            class="fgrid"
          >
            <input
              name={@password_form[:email].name}
              type="hidden"
              id="hidden_user_email"
              spellcheck="false"
              value={@current_email}
            />
            <.input
              field={@password_form[:password]}
              type="password"
              label="New password"
              icon="lock"
              autocomplete="new-password"
              spellcheck="false"
              required
            />
            <.input
              field={@password_form[:password_confirmation]}
              type="password"
              label="Confirm new password"
              icon="lock"
              autocomplete="new-password"
              spellcheck="false"
            />
            <div class="row" style="justify-content:flex-end">
              <.button variant="ghost" phx-disable-with="Saving…">Save password</.button>
            </div>
          </.form>
        </section>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    socket =
      case Accounts.update_user_email(socket.assigns.current_scope.user, token) do
        {:ok, _user} ->
          put_flash(socket, :info, "Email changed successfully.")

        {:error, _} ->
          put_flash(socket, :error, "Email change link is invalid or it has expired.")
      end

    {:ok, push_navigate(socket, to: ~p"/users/settings")}
  end

  def mount(_params, _session, socket) do
    user = socket.assigns.current_scope.user
    email_changeset = Accounts.change_user_email(user, %{}, validate_unique: false)
    password_changeset = Accounts.change_user_password(user, %{}, hash_password: false)

    socket =
      socket
      |> assign(:current_email, user.email)
      |> assign(:email_form, to_form(email_changeset))
      |> assign(:password_form, to_form(password_changeset))
      |> assign(:trigger_submit, false)
      |> assign(:gh_owned, Ooll.GitHub.Discovery.claimed_profile_for_user(user.id))
      |> assign(:page_title, "Settings")
      |> assign(:sudo, Accounts.sudo_mode?(user, -10))
      |> assign_profile(Accounts.change_profile(user), user)
      |> allow_upload(:avatar,
        accept: ~w(.jpg .jpeg .png .webp .heic .avif),
        max_entries: 1,
        max_file_size: Ooll.Media.max_bytes()
      )

    {:ok, socket}
  end

  defp assign_profile(socket, changeset, user) do
    assign(socket,
      profile_form: to_form(changeset, as: "profile"),
      skills_text: Enum.join(user.skills || [], ", "),
      roles_text: Enum.join(user.roles || [], ", "),
      links_text: Enum.map_join(user.links || [], "\n", & &1["url"])
    )
  end

  defp profile_params(params) do
    links =
      (params["links_text"] || "")
      |> String.split(~r/\s+/, trim: true)
      |> Enum.filter(&String.match?(&1, ~r{\Ahttps?://[^\s]+\z}))
      |> Enum.take(8)
      |> Enum.map(&%{"url" => &1})

    params
    |> Map.put("skills", [params["skills_text"] || ""])
    |> Map.put("roles", [params["roles_text"] || ""])
    |> Map.put("links", links)
    |> Map.update("country", nil, &if(&1 in [nil, ""], do: nil, else: &1))
  end

  def handle_event("toggle_gh_automation", _, socket) do
    case socket.assigns[:gh_owned] do
      nil ->
        {:noreply, socket}

      profile ->
        {:ok, updated} = Ooll.GitHub.Discovery.set_automation(profile, !profile.automation_enabled)

        {:noreply,
         socket
         |> assign(:gh_owned, updated)
         |> put_flash(:info, if(updated.automation_enabled, do: "Automated posts are on", else: "Automated posts are off"))}
    end
  end

  @impl true
  def handle_event("validate_profile", %{"profile" => params}, socket) do
    user = socket.assigns.current_scope.user

    cs =
      user
      |> Ooll.Accounts.User.profile_changeset(profile_params(params), validate_unique: false)
      |> Map.put(:action, :validate)

    {:noreply,
     assign(socket,
       profile_form: to_form(cs, as: "profile"),
       skills_text: params["skills_text"],
       roles_text: params["roles_text"],
       links_text: params["links_text"]
     )}
  end

  def handle_event("save_profile", %{"profile" => params}, socket) do
    case Accounts.update_profile(socket.assigns.current_scope.user, profile_params(params)) do
      {:ok, user} ->
        {:noreply,
         socket
         |> put_flash(:info, "Profile saved")
         |> assign(current_scope: %{socket.assigns.current_scope | user: user})
         |> assign_profile(Accounts.change_profile(user), user)}

      {:error, cs} ->
        {:noreply, assign(socket, profile_form: to_form(cs, as: "profile"))}
    end
  end

  def handle_event("validate_avatar", _, socket), do: {:noreply, socket}

  def handle_event("save_avatar", _, socket) do
    user = socket.assigns.current_scope.user

    keys =
      consume_uploaded_entries(socket, :avatar, fn %{path: path}, _ ->
        case Ooll.Media.store(path, :avatar) do
          {:ok, %{key: k}} -> {:ok, k}
          _ -> {:ok, nil}
        end
      end)

    case Enum.reject(keys, &is_nil/1) do
      [key | _] ->
        {:ok, user} = Accounts.update_avatar(user, key)

        {:noreply,
         socket
         |> assign(current_scope: %{socket.assigns.current_scope | user: user})
         |> put_flash(:info, "Photo updated")}

      [] ->
        {:noreply, put_flash(socket, :error, "That image couldn't be read. Try a JPG or PNG.")}
    end
  end

  def handle_event("validate_email", params, socket) do
    %{"user" => user_params} = params

    email_form =
      socket.assigns.current_scope.user
      |> Accounts.change_user_email(user_params, validate_unique: false)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, email_form: email_form)}
  end

  def handle_event("update_email", params, socket) do
    %{"user" => user_params} = params
    user = socket.assigns.current_scope.user

    if !Accounts.sudo_mode?(user) do
      {:noreply,
       socket
       |> put_flash(:info, "Log in again to change your email or password.")
       |> push_navigate(to: ~p"/users/log-in")}
    else
      do_update_email(socket, user, user_params)
    end
  end

  def handle_event("validate_password", params, socket) do
    %{"user" => user_params} = params

    password_form =
      socket.assigns.current_scope.user
      |> Accounts.change_user_password(user_params, hash_password: false)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, password_form: password_form)}
  end

  def handle_event("update_password", params, socket) do
    %{"user" => user_params} = params
    user = socket.assigns.current_scope.user

    if !Accounts.sudo_mode?(user) do
      {:noreply,
       socket
       |> put_flash(:info, "Log in again to change your email or password.")
       |> push_navigate(to: ~p"/users/log-in")}
    else
      do_update_password(socket, user, user_params)
    end
  end

  defp do_update_email(socket, user, user_params) do
    case Accounts.change_user_email(user, user_params) do
      %{valid?: true} = changeset ->
        Accounts.deliver_user_update_email_instructions(
          Ecto.Changeset.apply_action!(changeset, :insert),
          user.email,
          &url(~p"/users/settings/confirm-email/#{&1}")
        )

        info = "A link to confirm your email change has been sent to the new address."
        {:noreply, socket |> put_flash(:info, info)}

      changeset ->
        {:noreply, assign(socket, :email_form, to_form(changeset, action: :insert))}
    end
  end

  defp do_update_password(socket, user, user_params) do
    case Accounts.change_user_password(user, user_params) do
      %{valid?: true} = changeset ->
        {:noreply, assign(socket, trigger_submit: true, password_form: to_form(changeset))}

      changeset ->
        {:noreply, assign(socket, password_form: to_form(changeset, action: :insert))}
    end
  end
end
