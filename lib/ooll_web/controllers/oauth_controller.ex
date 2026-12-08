defmodule OollWeb.OAuthController do
  @moduledoc """
  Google and GitHub sign-in via Assent. A provider is enabled only when its
  client id + secret env vars are set (see config/runtime.exs).
  Callback URLs: https://ooll.space/auth/google/callback and /auth/github/callback
  """
  use OollWeb, :controller
  require Logger
  alias Ooll.Accounts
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

  defp normalize("github", info) do
    Map.merge(info, %{"preferred_username" => info["preferred_username"] || info["nickname"]})
  end

  defp normalize(_, info), do: info

  defp config(provider) do
    cfg = Application.get_env(:ooll, :oauth, [])

    with strategy when not is_nil(strategy) <- @strategies[provider],
         creds when is_list(creds) <- cfg[String.to_existing_atom(provider)] do
      {:ok, strategy,
       creds ++
         [
           redirect_uri: OollWeb.Endpoint.url() <> "/auth/#{provider}/callback",
           http_adapter: Assent.HTTPAdapter.Req
         ] ++
         if(provider == "github",
           do: [authorization_params: [scope: "read:user user:email"]],
           else: []
         )}
    else
      _ -> :error
    end
  end
end
