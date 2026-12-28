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
         {:ok, %{user: info}} <-
           strategy.callback(Keyword.put(config, :session_params, sp), params),
         {:ok, user} <- Accounts.login_with_oauth(provider, normalize(provider, info)) do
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
         {:ok, %{token: token}} <-
           strategy.callback(Keyword.put(config, :session_params, sp), params),
         {:ok, gh_user} <- github_user_from_token(token),
         {:ok, profile} <- Claims.complete_claim(attempt, user, gh_user["id"]) do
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

  defp github_user_from_token(token) do
    access =
      case token do
        %{} = map -> map[:access_token] || map["access_token"]
        _ -> nil
      end

    Client.get_authenticated_user(access)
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
