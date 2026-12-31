defmodule OollWeb.OAuthController do
  @moduledoc """
  Google and GitHub sign-in via Assent. A provider is enabled only when its
  client id + secret env vars are set (see config/runtime.exs).
  Callback URLs: https://ooll.space/auth/google/callback and /auth/github/callback

  Also handles claiming a GitHub-discovered profile. A claim starts a fresh
  GitHub OAuth flow with a short-lived claim attempt bound to the logged-in
  Ooll user and the current browser session. The numeric GitHub user ID is
  read from the authenticated GitHub API, never from client parameters.
  """
  use OollWeb, :controller
  require Logger
  alias Ooll.Accounts
  alias Ooll.GitHub.{Claims, Client, Discovery, Profile}
  alias OollWeb.UserAuth

  @strategies %{"google" => Assent.Strategy.Google, "github" => Assent.Strategy.Github}

  def enabled_providers do
    cfg = Application.get_env(:ooll, :oauth, [])
    for p <- ["google", "github"], cfg[String.to_existing_atom(p)], do: p
  end

  def request(conn, %{"provider" => provider}) do
    with {:ok, strategy, config} <- config(provider),
         {:ok, %{url: url, session_params: sp}} <- strategy.authorize_url(config) do
      conn
      |> put_session(:oauth_session_params, sp)
      |> redirect(external: url)
    else
      _ ->
        conn
        |> put_flash(:error, "That sign-in option isn't available.")
        |> redirect(to: ~p"/users/log-in")
    end
  end

  def callback(conn, %{"provider" => provider} = params) do
    case get_session(conn, :claim_attempt_id) do
      nil -> sign_in_callback(conn, provider, params)
      attempt_id -> claim_callback(conn, provider, params, attempt_id)
    end
  end

  @doc "Starts a fresh GitHub OAuth flow to prove ownership of a profile."
  def claim(conn, %{"profile_id" => profile_id}) do
    user = conn.assigns.current_scope && conn.assigns.current_scope.user

    with true <- Discovery.enabled?(),
         %Profile{} = profile <- Discovery.get_profile(profile_id),
         %{} = _ <- user,
         {:ok, attempt} <- Claims.start_claim(profile, user),
         {:ok, strategy, config} <- config("github", scope: "read:user"),
         {:ok, %{url: url, session_params: sp}} <- strategy.authorize_url(config) do
      conn
      |> delete_session(:oauth_session_params)
      |> put_session(:claim_attempt_id, attempt.id)
      |> put_session(:oauth_session_params, sp)
      |> redirect(external: url)
    else
      {:error, reason} when reason in [:already_claimed, :suppressed] ->
        conn
        |> put_flash(:error, claim_error(reason))
        |> redirect(to: ~p"/")

      _ ->
        conn
        |> put_flash(:error, "This profile can't be claimed right now.")
        |> redirect(to: ~p"/")
    end
  end

  defp sign_in_callback(conn, provider, params) do
    sp = get_session(conn, :oauth_session_params)

    with {:ok, strategy, config} <- config(provider),
         {:ok, %{user: info} = auth} <-
           strategy.callback(Keyword.put(config, :session_params, sp), params),
         {:ok, user} <- Accounts.login_with_oauth(provider, normalize(provider, info)) do
      user =
        if provider == "github" do
          token = Map.get(auth, :token)
          link_github_sign_in(user, info, token)
          import_github_avatar(user, info, token)
        else
          user
        end

      conn
      |> delete_session(:oauth_session_params)
      |> put_flash(:info, "Welcome, #{user.name}!")
      |> UserAuth.log_in_user(user, %{"remember_me" => "true"})
    else
      {:error, :email_required} ->
        conn
        |> put_flash(
          :error,
          "Your #{provider} account has no public verified email. Use email sign-up instead."
        )
        |> redirect(to: ~p"/users/log-in")

      other ->
        Logger.warning("oauth callback failed: #{inspect(other) |> String.slice(0, 300)}")

        conn
        |> put_flash(:error, "Sign-in failed. Please try again.")
        |> redirect(to: ~p"/users/log-in")
    end
  end

  defp claim_callback(conn, "github", params, attempt_id) do
    sp = get_session(conn, :oauth_session_params)
    user = conn.assigns.current_scope && conn.assigns.current_scope.user
    attempt = Claims.get_attempt(attempt_id)

    conn =
      conn
      |> delete_session(:claim_attempt_id)
      |> delete_session(:oauth_session_params)

    with {:ok, strategy, config} <- config("github"),
         %Accounts.User{} = user <- user,
         %Ooll.GitHub.ClaimAttempt{} = attempt <- attempt,
         true <- attempt.ooll_user_id == user.id,
         {:ok, %{token: token} = auth} <-
           strategy.callback(Keyword.put(config, :session_params, sp), params),
         {:ok, github_user_id} <- github_user_id(auth, token),
         {:ok, profile} <- Claims.complete_claim(attempt, user, github_user_id) do
      conn
      |> put_flash(
        :info,
        "Profile claimed. You now control this GitHub-discovered profile. Claiming does not add the verified check."
      )
      |> redirect(to: ~p"/u/#{profile.login}")
    else
      {:error, reason} when reason in [:already_claimed, :suppressed, :mismatch, :expired] ->
        conn
        |> put_flash(:error, claim_error(reason))
        |> redirect(to: ~p"/")

      {:error, reason} when reason in [:linked_elsewhere, :account_has_other_github] ->
        conn
        |> put_flash(:error, claim_error(reason))
        |> redirect(to: ~p"/users/settings")

      other ->
        Logger.warning("claim callback failed: #{inspect(other) |> String.slice(0, 300)}")

        conn
        |> put_flash(:error, "GitHub verification failed. Please try again.")
        |> redirect(to: ~p"/")
    end
  end

  defp claim_callback(conn, _provider, _params, _attempt_id) do
    conn
    |> delete_session(:claim_attempt_id)
    |> delete_session(:oauth_session_params)
    |> put_flash(:error, "GitHub verification failed. Please try again.")
    |> redirect(to: ~p"/")
  end

  # The OAuth callback already returns the authenticated GitHub user from the
  # strategy. Read the numeric GitHub ID from it first, and only call the API
  # with the token when that data is missing.
  defp github_user_id(auth, token) do
    user =
      (is_map(auth) && (Map.get(auth, :user) || Map.get(auth, "user"))) || %{}

    id =
      if is_map(user), do: user["sub"] || user["id"] || user[:sub] || user[:id], else: nil

    cond do
      id not in [nil, ""] ->
        {:ok, to_string(id)}

      true ->
        with access when is_binary(access) and access != "" <- access_token(token),
             {:ok, %{"id" => fetched}} when fetched not in [nil, ""] <-
               Client.get_authenticated_user(access) do
          {:ok, fetched}
        else
          _ -> {:error, :github_user_unavailable}
        end
    end
  end

  defp access_token(%{access_token: t}) when is_binary(t), do: t
  defp access_token(%{"access_token" => t}) when is_binary(t), do: t
  defp access_token(t) when is_binary(t), do: t
  defp access_token(_), do: nil

  defp link_github_sign_in(user, info, token) do
    info = if(info["sub"] in [nil, ""] and info["id"] in [nil, ""], do: fetch_github_info(token) || info, else: info)
    uid = info["sub"] || info["id"]
    login = info["login"] || info["preferred_username"] || info["nickname"]

    if uid not in [nil, ""] do
      try do
        Ooll.GitHub.AccountLinks.link_on_sign_in(user, to_string(uid), login, info["email"])
      rescue
        _ -> :ok
      catch
        _, _ -> :ok
      end
    end

    :ok
  end

  # Copy the GitHub profile picture into Ooll when the user has no avatar yet.
  # Only https GitHub avatar URLs are accepted. Failures never block sign-in.
  defp import_github_avatar(%Accounts.User{avatar_key: key} = user, _info, _token)
       when is_binary(key) and key != "",
       do: user

  defp import_github_avatar(user, info, token) do
    url =
      info["avatar_url"] || info["picture"] ||
        ((fetch_github_info(token) || %{})["avatar_url"])

    case url do
      url when is_binary(url) and url != "" ->
        case Accounts.import_remote_avatar(user, url) do
          {:ok, updated} -> updated
          _ -> user
        end

      _ ->
        user
    end
  rescue
    _ -> user
  catch
    _, _ -> user
  end

  defp fetch_github_info(token) do
    case access_token(token) do
      nil ->
        nil

      access ->
        case Client.get_authenticated_user(access) do
          {:ok, info} when is_map(info) -> info
          _ -> nil
        end
    end
  end

  defp claim_error(:mismatch), do: "That GitHub account does not own this profile."
  defp claim_error(:already_claimed), do: "This profile was already claimed."
  defp claim_error(:suppressed), do: "This profile is not available for claiming."
  defp claim_error(:expired), do: "The claim request expired. Please try again."

  defp claim_error(:linked_elsewhere),
    do: "This GitHub account is already linked to another Ooll account."

  defp claim_error(:account_has_other_github),
    do: "Your Ooll account is linked to a different GitHub account."

  defp normalize("github", info) do
    Map.merge(info, %{"preferred_username" => info["preferred_username"] || info["nickname"]})
  end

  defp normalize(_, info), do: info

  defp config(provider, opts \\ []) do
    cfg = Application.get_env(:ooll, :oauth, [])
    scope = Keyword.get(opts, :scope, "read:user user:email")

    with strategy when not is_nil(strategy) <- @strategies[provider],
         creds when is_list(creds) <- cfg[String.to_existing_atom(provider)] do
      {:ok, strategy,
       creds ++
         [
           redirect_uri: OollWeb.Endpoint.url() <> "/auth/#{provider}/callback",
           http_adapter: Assent.HTTPAdapter.Req
         ] ++
         if(provider == "github",
           do: [authorization_params: [scope: scope]],
           else: []
         )}
    else
      _ -> :error
    end
  end
end
