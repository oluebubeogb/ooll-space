defmodule Ooll.GitHub.Client do
  @moduledoc """
  Thin Req-based GitHub REST API client. Adds auth headers, conditional
  requests (ETag), pagination helpers, parses rate-limit responses and
  returns normalized errors. Never logs tokens.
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

  def list_org_members(org, opts \\ []) do
    page = Keyword.get(opts, :page, 1)

    get(
      "/orgs/#{URI.encode_www_form(org)}/public_members?" <>
        URI.encode_query(%{"per_page" => 50, "page" => page})
    )
  end

  def list_contributors(owner, repo, opts \\ []) do
    page = Keyword.get(opts, :page, 1)

    get(
      "/repos/#{URI.encode_www_form(owner)}/#{URI.encode_www_form(repo)}/contributors?" <>
        URI.encode_query(%{"per_page" => Keyword.get(opts, :per_page, 10), "page" => page})
    )
  end

  def list_releases(owner, repo, opts \\ []) do
    params = %{
      "per_page" => Keyword.get(opts, :per_page, 10),
      "page" => Keyword.get(opts, :page, 1)
    }

    get("/repos/#{URI.encode_www_form(owner)}/#{URI.encode_www_form(repo)}/releases?" <> URI.encode_query(params))
  end

  def list_tags(owner, repo, opts \\ []) do
    params = %{
      "per_page" => Keyword.get(opts, :per_page, 30),
      "page" => Keyword.get(opts, :page, 1)
    }

    get("/repos/#{URI.encode_www_form(owner)}/#{URI.encode_www_form(repo)}/tags?" <> URI.encode_query(params))
  end

  def list_commits(owner, repo, opts \\ []) do
    params =
      %{"per_page" => Keyword.get(opts, :per_page, 20), "page" => Keyword.get(opts, :page, 1)}
      |> put_opt("since", Keyword.get(opts, :since))
      |> put_opt("author", Keyword.get(opts, :author))

    get("/repos/#{URI.encode_www_form(owner)}/#{URI.encode_www_form(repo)}/commits?" <> URI.encode_query(params))
  end

  def search_issues(query, opts \\ []) do
    params = %{
      "q" => query,
      "sort" => Keyword.get(opts, :sort, "updated"),
      "order" => "desc",
      "per_page" => Keyword.get(opts, :per_page, 20),
      "page" => Keyword.get(opts, :page, 1)
    }

    get("/search/issues?" <> URI.encode_query(params))
  end

  @doc "One commit with its changed files (name, additions, deletions, patch)."
  def get_commit(owner, repo, sha) do
    get(
      "/repos/#{URI.encode_www_form(owner)}/#{URI.encode_www_form(repo)}/commits/" <>
        URI.encode_www_form(to_string(sha))
    )
  end

  @doc "One file in a repository. Returns base64 content from the GitHub contents API."
  def get_file(owner, repo, path, ref \\ nil) do
    query = if is_binary(ref) and ref != "", do: "?ref=" <> URI.encode_www_form(ref), else: ""

    get(
      "/repos/#{URI.encode_www_form(owner)}/#{URI.encode_www_form(repo)}/contents/" <>
        URI.encode_www_form(path) <> query
    )
  end

  @doc "Recursive file tree for one repository ref (branch or SHA)."
  def get_tree(owner, repo, ref) do
    get(
      "/repos/#{URI.encode_www_form(owner)}/#{URI.encode_www_form(repo)}/git/trees/" <>
        URI.encode_www_form(to_string(ref)) <> "?recursive=1"
    )
  end

  defp put_opt(params, _key, nil), do: params
  defp put_opt(params, key, value), do: Map.put(params, key, value)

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

  @doc """
  GET request that also returns the ETag. Pass `etag:` to make the request
  conditional; a 304 response returns `{:ok, :not_modified, %{etag: etag}}`.
  """
  def get_with_meta(path, opts \\ []) do
    token = Keyword.get(opts, :token) || Application.get_env(:ooll, :github_token)

    headers =
      [
        {"accept", "application/vnd.github+json"},
        {"user-agent", @ua},
        {"x-github-api-version", "2022-11-28"}
      ] ++
        if(token in [nil, ""], do: [], else: [{"authorization", "Bearer #{token}"}]) ++
        case Keyword.get(opts, :etag) do
          nil -> []
          etag -> [{"if-none-match", etag}]
        end

    case Req.get(@api <> path, headers: headers, receive_timeout: 10_000, retry: false) do
      {:ok, %Req.Response{status: 304, headers: resp_headers}} ->
        {:ok, :not_modified, %{etag: header(resp_headers, "etag") || Keyword.get(opts, :etag)}}

      {:ok, %Req.Response{status: 200, body: body, headers: resp_headers}} ->
        {:ok, body,
         %{
           etag: header(resp_headers, "etag"),
           rate_remaining: parse_int(header(resp_headers, "x-ratelimit-remaining")),
           rate_reset: reset_at(resp_headers),
           link: header(resp_headers, "link")
         }}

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

  defp get(path, opts \\ []) do
    case get_with_meta(path, opts) do
      {:ok, body, _meta} -> {:ok, body}
      other -> other
    end
  end

  defp header(headers, name) do
    case Map.get(headers, name) do
      [v | _] -> v
      _ -> nil
    end
  end

  defp parse_int(nil), do: nil

  defp parse_int(str) when is_binary(str) do
    case Integer.parse(String.trim(str)) do
      {i, _} -> i
      _ -> nil
    end
  end

  defp parse_int(_), do: nil

  defp rate_limited?(headers) do
    header(headers, "x-ratelimit-remaining") == "0" or header(headers, "retry-after") != nil
  end

  defp reset_at(headers) do
    with value when is_binary(value) <- header(headers, "x-ratelimit-reset"),
         {unix, _} <- Integer.parse(String.trim(value)),
         {:ok, dt} <- DateTime.from_unix(unix) do
      dt
    else
      _ ->
        with value when is_binary(value) <- header(headers, "retry-after"),
             {seconds, _} <- Integer.parse(String.trim(value)) do
          DateTime.add(DateTime.utc_now(:second), seconds, :second)
        else
          _ -> DateTime.add(DateTime.utc_now(:second), 60, :second)
        end
    end
  end
end
