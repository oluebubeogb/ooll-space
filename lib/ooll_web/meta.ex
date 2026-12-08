defmodule OollWeb.Meta do
  @moduledoc "Open Graph / Twitter meta for link previews (WhatsApp, X, LinkedIn)."

  @default_desc "Where African builders show what they're building. Post daily inputs, get honest threads, find collaborators and investors."

  def build(assigns) do
    m = assigns[:meta] || %{}
    base = OollWeb.Endpoint.url()

    image = m[:image] || base <> "/images/og-default.png"

    %{
      title: m[:title] || assigns[:page_title] || "ooll.space",
      description: m[:description] || @default_desc,
      url: m[:url] || base <> (assigns[:current_path] || "/"),
      image: if(String.starts_with?(image, "http"), do: image, else: base <> image),
      image_alt: m[:image_alt],
      type: m[:type] || "website",
      card: if(m[:image], do: "summary_large_image", else: "summary_large_image")
    }
  end
end
