defmodule OollWeb.Format do
  @moduledoc "Small display helpers: relative times, numbers, initials, colours."

  # The site shows all times in GMT+1 (West Africa Time, no daylight saving).
  @gmt1_offset_seconds 3600
  @gmt1_label "GMT+1"

  def gmt1_label, do: @gmt1_label

  @doc "Shift a UTC DateTime or NaiveDateTime to GMT+1."
  def gmt1(nil), do: nil
  def gmt1(%DateTime{} = dt), do: DateTime.add(dt, @gmt1_offset_seconds, :second)
  def gmt1(%NaiveDateTime{} = n), do: n |> DateTime.from_naive!("Etc/UTC") |> gmt1()

  @doc "Format a UTC DateTime or NaiveDateTime in GMT+1."
  def gmt1(nil, _format), do: ""
  def gmt1(dt, format), do: dt |> gmt1() |> Calendar.strftime(format)

  def ago(nil), do: ""

  def ago(%DateTime{} = dt) do
    s = max(DateTime.diff(DateTime.utc_now(), dt), 0)

    cond do
      s < 60 -> "now"
      s < 3600 -> "#{div(s, 60)}m"
      s < 86_400 -> "#{div(s, 3600)}h"
      s < 7 * 86_400 -> "#{div(s, 86_400)}d"
      s < 60 * 86_400 -> "#{div(s, 7 * 86_400)}w"
      true -> Calendar.strftime(dt, "%b %-d, %Y")
    end
  end

  def ago(%NaiveDateTime{} = n), do: ago(DateTime.from_naive!(n, "Etc/UTC"))

  def ago_long(dt) do
    case ago(dt) do
      "now" -> "just now"
      "" -> ""
      a -> if String.match?(a, ~r/^\d+[mhdw]$/), do: long_unit(a) <> " ago", else: a
    end
  end

  defp long_unit(a) do
    {n, u} = Integer.parse(a)

    unit =
      %{"m" => "minute", "h" => "hour", "d" => "day", "w" => "week"}[u]

    "#{n} #{unit}#{if n == 1, do: "", else: "s"}"
  end

  def started(dt) do
    case ago_long(dt) do
      "just now" -> "started today"
      s -> "started " <> s
    end
  end

  def num(nil), do: "0"

  def num(n) when is_integer(n) do
    n
    |> Integer.to_string()
    |> String.reverse()
    |> String.replace(~r/(\d{3})(?=\d)/, "\\1,")
    |> String.reverse()
  end

  def num(n), do: to_string(n)

  @doc "Compact money text: 350000 -> 350k, 1700000 -> 1.7m."
  def short_money(n) when is_integer(n) and n >= 1_000_000 do
    m = n / 1_000_000

    if m == Float.round(m), do: "#{trunc(m)}m", else: "#{Float.round(m, 1)}m"
  end

  def short_money(n) when is_integer(n) and n >= 1_000 do
    k = n / 1_000

    if k == Float.round(k), do: "#{trunc(k)}k", else: "#{Float.round(k, 1)}k"
  end

  def short_money(n), do: to_string(n)

  def initials(text) when is_binary(text) do
    words = String.split(text, ~r/[\s\-_]+/, trim: true)

    case words do
      [one] -> one |> String.slice(0, 2) |> String.upcase()
      [a, b | _] -> String.upcase(String.first(a) <> String.first(b))
      _ -> "?"
    end
  end

  def initials(_), do: "?"

  def day_label(dt) do
    today = Date.utc_today()
    d = DateTime.to_date(dt)

    cond do
      d == today -> "Today"
      d == Date.add(today, -1) -> "Yesterday"
      true -> Calendar.strftime(d, "%a %-d %b")
    end
  end

  def host(url) do
    case URI.parse(url || "") do
      %URI{host: h, path: p} when is_binary(h) ->
        h = String.replace_prefix(h, "www.", "")
        if h == "github.com" and p, do: h <> String.trim_trailing(p, "/"), else: h

      _ ->
        url
    end
  end

  @country_names %{
    "NG" => "Nigeria",
    "GH" => "Ghana",
    "KE" => "Kenya",
    "ZA" => "South Africa",
    "EG" => "Egypt",
    "RW" => "Rwanda",
    "UG" => "Uganda",
    "TZ" => "Tanzania",
    "ET" => "Ethiopia",
    "SN" => "Senegal",
    "CI" => "Côte d'Ivoire",
    "CM" => "Cameroon",
    "MA" => "Morocco",
    "TN" => "Tunisia",
    "ZM" => "Zambia",
    "ZW" => "Zimbabwe",
    "BW" => "Botswana",
    "BJ" => "Benin",
    "TG" => "Togo",
    "MZ" => "Mozambique"
  }
  def country_name(code), do: Map.get(@country_names, code, code)
  def countries, do: @country_names |> Enum.sort_by(&elem(&1, 1))

  @doc "Input kind for display: field-test -> field test."
  def kind_label(nil), do: ""
  def kind_label(kind), do: String.replace(kind, "-", " ")
end
