defmodule Ooll.Markdown do
  @moduledoc """
  Markdown -> safe HTML. Raw HTML is escaped by the renderer and the result is
  sanitised again (defence in depth). Links get target=_blank rel=noopener.
  """

  def to_html(nil), do: ""
  def to_html(""), do: ""

  @bare_site_link ~r/(?<![A-Za-z0-9@\/._-])((?:www\.)?ooll\.space\/[A-Za-z0-9][A-Za-z0-9_\-\/]*)/

  def to_html(markdown) when is_binary(markdown) do
    markdown
    |> link_bare_site_links()
    |> MDEx.to_html!(
      extension: [autolink: true, strikethrough: true, tasklist: false, table: true],
      parse: [smart: true],
      render: [escape: true, hardbreaks: true]
    )
    |> HtmlSanitizeEx.markdown_html()
    |> external_links()
  end

  defp link_bare_site_links(text), do: Regex.replace(@bare_site_link, text, "https://\\1")

  @doc "Adds target=_blank and rel=noopener noreferrer to every link."
  def external_links(html) do
    Regex.replace(~r/<a\s+href="([^"]*)"[^>]*>/i, html, fn _, href ->
      ~s(<a href="#{href}" target="_blank" rel="noopener noreferrer nofollow ugc">)
    end)
  end

  @doc "Plain-text excerpt for previews and meta tags."
  def excerpt(nil, _), do: ""

  def excerpt(text, max) do
    text
    |> String.replace(~r/[#*_>`\[\]]/, "")
    |> String.replace(~r/\s+/, " ")
    |> String.trim()
    |> then(fn t ->
      if String.length(t) > max, do: String.slice(t, 0, max - 1) <> "…", else: t
    end)
  end
end
