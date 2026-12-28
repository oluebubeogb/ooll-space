defmodule Ooll.GitHub.Client do
  @moduledoc """
  Thin Req-based GitHub REST API client. Adds auth headers, parses rate-limit
  responses and returns normalized errors. Never logs tokens.
  """

  @api "https://api.github.com"
  @ua "ooll.space github discovery"

  def get_user(login), do: get("/users/#{URI.encode_www_form(login)}")

  def get_authenticated_user(token) when is_binary(token) and token != "",
    do: get("/user", token: token)

  def get_authenticated_user(_), do: {:error, :no_token}

  def get_repo(owner, repo),
    do: get("/repos/#{URI.encode_www_form(owner)}/#{URI.encode_www_form(repo)}")

  def list_user_repos(login),
    do: get("/users/#{URI.encode_www_form(login)}/repos?per_page=100&sort=pushed")

  def search_repos(query, opts \\ []) do
    params = %{
      "q" => query,
      "sort" => "updated",
      "order" => "desc",
      "per_page" => Keyword.get(opts, :per_page, 20),
      "page" => Keyword.get(opts, :page, 1)
    }

    get("/search/repositories?" <> URI.encode_query(params))
  end

  defp get(path, opts \\ []) do
    token = Keyword.get(opts, :token) || Application.get_env(:ooll, :github_token)

    headers =
      [
        {"accept", "application/vnd.github+json"},
        {"user-agent", @ua},
        {"x-github-api-version", "2022-11-28"}
      ] ++
        if(token in [nil, ""], do: [], else: [{"authorization", "Bearer #{token}"}])

    case Req.get(@api <> path, headers: headers, receive_timeout: 10_000, retry: false) do
      {:ok, %Req.Response{status: 200, body: body}} ->
        {:ok, body}

      {:ok, %Req.Response{status: 404}} ->
        {:error, :not_found}

      {:ok, %Req.Response{status: status, headers: resp_headers}} when status in [403, 429] ->
        if rate_limited?(resp_headers),
          do: {:error, {:rate_limited, reset_at(resp_headers)}},
          else: {:error, {:http, status}}

      {:ok, %Req.Response{status: status}} ->
        {:error, {:http, status}}

      {:error, reason} ->
        {:error, {:network, reason}}
    end
  end

  defp rate_limited?(headers) do
    Map.get(headers, "x-ratelimit-remaining") == ["0"] or
      headers |> Map.get("retry-after") |> List.first() != nil
  end

  defp reset_at(headers) do
    with [value | _] <- Map.get(headers, "x-ratelimit-reset"),
         {unix, _} <- Integer.parse(String.trim(value)),
         {:ok, dt} <- DateTime.from_unix(unix) do
      dt
    else
      _ ->
        with [value | _] <- Map.get(headers, "retry-after"),
             {seconds, _} <- Integer.parse(String.trim(value)) do
          DateTime.add(DateTime.utc_now(:second), seconds, :second)
        else
          _ -> DateTime.add(DateTime.utc_now(:second), 60, :second)
        end
    end
  end
end
