defmodule Ooll.LinkMeta do
  @moduledoc """
  Fetches metadata for project links:
    * GitHub repos -> stars, language, last push, description (GitHub API,
      optional GITHUB_TOKEN for higher limits)
    * any other link -> Open Graph preview (title, description, image, site)
  Results are cached on the link row and refreshed by a cron job.
  Requests to private/loopback addresses are refused (SSRF protection).
  """
  import Ecto.Query
  alias Ooll.Repo
  alias Ooll.Projects.ProjectLink

  @ua "ooll.space link preview (+https://ooll.space)"

  def refresh(%ProjectLink{} = link) do
    meta =
      case github_repo(link.url) do
        {owner, repo} -> github(owner, repo)
        nil -> open_graph(link.url)
      end

    link
    |> Ecto.Changeset.change(meta: meta || link.meta, fetched_at: DateTime.utc_now(:second))
    |> Repo.update()
  end

  def stale_links(limit \\ 50) do
    cutoff = DateTime.add(DateTime.utc_now(), -12, :hour)

    Repo.all(
      from l in ProjectLink,
        where: is_nil(l.fetched_at) or l.fetched_at < ^cutoff,
        order_by: [asc_nulls_first: l.fetched_at],
        limit: ^limit,
        select: l.id
    )
  end

  def github_repo(url) do
    case Regex.run(~r{^https?://(?:www\.)?github\.com/([\w.\-]+)/([\w.\-]+)}i, url) do
      [_, owner, repo] -> {owner, String.replace_suffix(repo, ".git", "")}
      _ -> nil
    end
  end

  defp github(owner, repo) do
    headers =
      [{"accept", "application/vnd.github+json"}, {"user-agent", @ua}] ++
        case Application.get_env(:ooll, :github_token) do
          t when t in [nil, ""] -> []
          t -> [{"authorization", "Bearer #{t}"}]
        end

    case Req.get("https://api.github.com/repos/#{owner}/#{repo}",
           headers: headers,
           receive_timeout: 10_000,
           retry: false
         ) do
      {:ok, %{status: 200, body: b}} ->
        %{
          "type" => "github",
          "full_name" => b["full_name"],
          "description" => b["description"],
          "stars" => b["stargazers_count"],
          "forks" => b["forks_count"],
          "language" => b["language"],
          "pushed_at" => b["pushed_at"],
          "homepage" => b["homepage"]
        }

      _ ->
        nil
    end
  end

  def open_graph(url) do
    with true <- safe_url?(url),
         {:ok, %{status: 200, body: body, headers: headers}} <-
           Req.get(url,
             headers: [{"user-agent", @ua}, {"accept", "text/html"}],
             receive_timeout: 8_000,
             max_redirects: 3,
             retry: false,
             decode_body: false,
             into: limited_collector(1_000_000)
           ),
         true <- html?(headers),
         {:ok, doc} <- Floki.parse_document(body) do
      meta = fn names ->
        Enum.find_value(names, fn n ->
          doc
          |> Floki.find("meta[property='#{n}'], meta[name='#{n}']")
          |> Floki.attribute("content")
          |> List.first()
        end)
      end

      title = meta.(["og:title", "twitter:title"]) || doc |> Floki.find("title") |> Floki.text()

      %{
        "type" => "og",
        "title" => title |> to_string() |> String.trim() |> String.slice(0, 140),
        "description" =>
          meta.(["og:description", "description", "twitter:description"]) |> trim(280),
        "image" => meta.(["og:image", "twitter:image"]) |> absolute(url),
        "site" => meta.(["og:site_name"]) |> trim(60)
      }
    else
      _ -> nil
    end
  end

  defp limited_collector(max) do
    fn {:data, data}, {req, resp} ->
      body = (resp.body || "") <> data

      if byte_size(body) > max,
        do: {:halt, {req, %{resp | body: binary_part(body, 0, max)}}},
        else: {:cont, {req, %{resp | body: body}}}
    end
  end

  defp html?(headers) do
    headers
    |> Map.get("content-type", [])
    |> Enum.any?(&String.contains?(&1, "html"))
  end

  defp trim(nil, _), do: nil
  defp trim(s, n), do: s |> String.trim() |> String.slice(0, n)

  defp absolute(nil, _), do: nil
  defp absolute(img, base), do: URI.merge(base, img) |> to_string()

  @doc "Refuse non-http(s) URLs and hosts resolving to private ranges."
  def safe_url?(url) do
    case URI.parse(url) do
      %URI{scheme: s, host: host} when s in ["http", "https"] and is_binary(host) ->
        case :inet.getaddrs(String.to_charlist(host), :inet) do
          {:ok, addrs} -> Enum.all?(addrs, &public_ip?/1)
          _ -> false
        end

      _ ->
        false
    end
  end

  defp public_ip?({10, _, _, _}), do: false
  defp public_ip?({127, _, _, _}), do: false
  defp public_ip?({0, _, _, _}), do: false
  defp public_ip?({169, 254, _, _}), do: false
  defp public_ip?({172, b, _, _}) when b in 16..31, do: false
  defp public_ip?({192, 168, _, _}), do: false
  defp public_ip?({100, b, _, _}) when b in 64..127, do: false
  defp public_ip?(_), do: true
end
