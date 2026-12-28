defmodule Ooll.GitHub.URL do
  @moduledoc """
  Validates and normalizes GitHub profile, repository and username inputs.
  Rejects lookalike hosts and unsupported paths.
  """

  @reserved ~w(
    about account apps blog business collections contact customer-stories dashboard developer
    docs education enterprise events explore features gist home issues join login logout
    marketplace new notifications organizations orgs pricing pulls readme search security
    settings signup site sponsors stars topics trending users watching
  )

  @login_re ~r/^[A-Za-z0-9](?:[A-Za-z0-9-]{0,37}[A-Za-z0-9])?$/
  @repo_re ~r/^[A-Za-z0-9._-]+$/

  @doc """
  Parses an input into a map with `:type` (`:profile` or `:repository`),
  `:login`, `:owner` and `:repo`.
  """
  def parse(input) when is_binary(input) do
    input = String.trim(input)

    cond do
      input == "" ->
        {:error, :empty}

      String.starts_with?(String.downcase(input), ["http://", "https://"]) ->
        parse_url(input)

      String.contains?(input, "/") ->
        {:error, :invalid_url}

      true ->
        profile(input)
    end
  end

  def parse(_), do: {:error, :invalid_input}

  defp parse_url(input) do
    case URI.parse(input) do
      %URI{scheme: scheme, host: host, path: path}
      when scheme in ["http", "https"] and is_binary(host) and is_binary(path) ->
        if String.downcase(host) in ["github.com", "www.github.com"] do
          parse_path(path)
        else
          {:error, :unsupported_host}
        end

      _ ->
        {:error, :invalid_url}
    end
  end

  defp parse_path(path) do
    case path |> String.split("/", trim: true) do
      [login] ->
        profile(login)

      [owner, repo | rest] ->
        if rest == [] do
          repo = repo |> String.replace_suffix(".git", "")

          cond do
            reserved?(owner) -> {:error, :invalid_input}
            not Regex.match?(@login_re, owner) -> {:error, :invalid_input}
            not Regex.match?(@repo_re, repo) or repo in [".", ".."] -> {:error, :invalid_input}
            true -> {:ok, %{type: :repository, login: owner, owner: owner, repo: repo}}
          end
        else
          {:error, :unsupported_url}
        end

      _ ->
        {:error, :invalid_input}
    end
  end

  defp profile(login) do
    cond do
      not Regex.match?(@login_re, login) -> {:error, :invalid_input}
      reserved?(login) -> {:error, :invalid_input}
      true -> {:ok, %{type: :profile, login: login, owner: login, repo: nil}}
    end
  end

  defp reserved?(name), do: String.downcase(name) in @reserved
end
