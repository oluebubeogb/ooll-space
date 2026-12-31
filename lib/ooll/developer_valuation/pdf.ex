defmodule Ooll.DeveloperValuation.Pdf do
  @moduledoc """
  Small dependency-free PDF writer for valuation reports. It writes text-only
  A4 pages with the standard Helvetica fonts. Text is reduced to plain ASCII
  and long lines are wrapped. No external service or library is needed.
  """

  @width 595
  @height 842
  @margin 48
  @line_height 19
  @char_width 0.47
  @lines_per_page 39

  @doc "Builds a PDF binary from a structured report map."
  def from_report(report, opts \\ %{}) when is_map(report) do
    lines =
      report
      |> report_lines(opts)
      |> Enum.flat_map(fn
        {:space} -> [{:space}]
        {style, size, text} -> wrap(text, style, size)
      end)

    pages =
      lines
      |> Enum.chunk_every(@lines_per_page)
      |> case do
        [] -> [[{:text, 10, "No report content."}]]
        list -> list
      end

    build_pdf(pages)
  end

  @doc "Plain text lines for the report in the standard 9-section order."
  def report_lines(report, opts \\ %{}) do
    username =
      Map.get(opts, "username") || Map.get(opts, :username) ||
        get_in(report, ["developer_overview", "login"]) || "developer"

    header = [
      {:bold, 16, "Developer Valuation Report"},
      {:text, 10, "Independent public-evidence assessment for @#{username}"},
      {:text, 9, "Methodology v#{report["methodology_version"] || "1.2"} - generated #{date_text(report["generated_at"])}"},
      {:text, 9, "This is an independent assessment. It is decision support only, not a salary offer or a hiring decision."},
      {:space}
    ]

    header ++
      overview_lines(report) ++
      ownership_lines(report) ++
      competency_lines(report) ++
      strengths_lines(report) ++
      gaps_lines(report) ++
      seniority_lines(report) ++
      salary_lines(report) ++
      hiring_lines(report) ++
      methodology_lines(report)
  end

  # ---------------------------------------------------------------- sections

  defp overview_lines(report) do
    o = report["developer_overview"] || %{}

    section("1. Developer overview", [
      {:text, 10, "Name: #{o["name"] || "not provided"} (@#{o["login"] || "unknown"})"},
      {:text, 10, "ooll.space: https://ooll.space/u/#{o["login"] || username_text(o)}"},
      {:text, 10, "GitHub: #{o["profile_url"] || "https://github.com/" <> to_string(o["login"] || "")}"},
      {:text, 10, "Role: #{human(report["selected"]["role"])} - seniority class: #{get_in(report, ["seniority_assessment", "classification"]) || "not available"}"},
      {:text, 10, "Overall technical score: #{o["technical_score"] || "not available"}/100 - original work share: #{o["original_work_percent"] || 0}%"},
      {:text, 10, "Public repositories considered: #{o["public_repositories"] || 0}"},
      compensation_line(report),
      {:text, 9, "Data source: " <> if(o["live"] == true, do: "fresh public GitHub fetch on #{date_text(o["fetched_at"])}", else: "stored public metadata (live fetch was not available)")},
      {:spaced, 9, o["summary"]}
    ])
  end

  defp compensation_line(report) do
    comp = report["compensation"] || %{}

    if comp["available"] == true and is_integer(comp["min"]) and is_integer(comp["max"]) do
      region =
        Ooll.DeveloperValuation.label("regions", get_in(report, ["selected", "region"]) || "")

      {:text, 10,
       "Market compensation estimate: #{comp["currency"]} #{short_money(comp["min"])} - #{comp["currency"]} #{short_money(comp["max"])} per month (#{String.downcase(to_string(comp["basis"] || "gross"))}, #{region})."}
    else
      {:text, 10, "Market compensation estimate: not available"}
    end
  end

  defp ownership_lines(report) do
    own = report["portfolio_ownership"] || %{}

    rows =
      (own["contributions"] || [])
      |> Enum.take(8)
      |> Enum.map(fn c ->
        {:text, 9, " - #{c["repo"]} (credit #{c["credit"]}): #{c["evidence"]}"}
      end)

    section(
      "2. GitHub portfolio and ownership analysis",
      [{:text, 10, own["summary"] || "No ownership analysis stored."}] ++ rows ++
        [{:text, 9, own["note"] || "Forks get credit only for verified changes."}]
    )
  end

  defp competency_lines(report) do
    data = report["competency_scores"] || %{}
    comps = data["competencies"] || []

    rows =
      Enum.flat_map(comps, fn c ->
        score_line =
          if is_integer(c["score"]) do
            {:text, 10, "#{c["label"]} (weight #{weight_percent(c["weight"])}): #{c["score"]}/100 - confidence #{c["confidence"]}"}
          else
            {:text, 10, "#{c["label"]} (weight #{weight_percent(c["weight"])}): Insufficient public evidence"}
          end

        evidence =
          (c["evidence"] || [])
          |> Enum.reject(&(&1 == "Insufficient public evidence"))
          |> Enum.take(2)
          |> Enum.map(fn e -> {:text, 9, "    - #{e}"} end)

        [score_line | evidence]
      end)

    section(
      "3. Technical competency scores",
      [{:text, 10, "Overall technical score: #{data["technical_score"] || "not available"}/100"}] ++
        rows ++ [{:text, 9, data["weights_note"] || ""}]
    )
  end

  defp strengths_lines(report) do
    items = report["technical_strengths"] || []
    section("4. Technical strengths", bullets(items, "No category reached the strength threshold yet."))
  end

  defp gaps_lines(report) do
    items = report["gaps_risks"] || []
    section("5. Gaps and risks", bullets(items, "No evidence gaps were found by the rubric."))
  end

  defp seniority_lines(report) do
    s = report["seniority_assessment"] || %{}

    section("6. Seniority classification", [
      {:text, 11, "Classification: #{s["classification"] || "Not available"}"},
      {:spaced, 10, s["justification"]}
    ] ++ bullets(s["factors"] || [], nil))
  end

  defp salary_lines(report) do
    s = report["estimated_salary"] || %{}

    if s == %{} do
      []
    else
      range =
        if s["available"] == true do
          {:bold, 14, "Estimated monthly salary: #{s["range_text"]}"}
        else
          {:bold, 12, "Estimated monthly salary: not available"}
        end

      impact = get_in(s, ["expectation_impact", "note"])

      section(
        "7. Estimated market salary",
        [
          range,
          {:text, 10, s["context_line"] || ""},
          {:text, 9, "Based on demonstrated technical ability, seniority, stack relevance, location and current market benchmarks."}
        ] ++ bullets(s["drivers"] || [], nil) ++ [{:spaced, 9, impact}]
      )
    end
  end

  defp hiring_lines(report) do
    h = report["hiring_recommendation"] || %{}

    questions =
      (h["interview_questions"] || [])
      |> Enum.with_index(1)
      |> Enum.map(fn {q, i} -> {:text, 10, "#{i}. #{q}"} end)

    section(
      "8. Hiring recommendation and interview questions",
      [
        {:bold, 11, h["recommendation"] || "Not available"},
        {:spaced, 10, h["summary"]},
        {:spaced, 10, h["next_step"]},
        {:text, 10, "Recommended interview questions:"}
      ] ++ questions ++ [{:spaced, 9, h["note"]}]
    )
  end

  defp methodology_lines(report) do
    m = report["evidence_methodology"] || %{}
    live = m["live"] || %{}

    section(
      "9. Evidence confidence and methodology notes",
      [
        {:text, 10, "Confidence: #{m["confidence"] || report["confidence"] || "unknown"}"},
        {:spaced, 10, m["confidence_reason"] || report["confidence_reason"]},
        {:text, 10, "Methodology version: #{m["methodology_version"] || report["methodology_version"]}"},
        {:text, 10, "Benchmark source: #{m["benchmark_source"] || "not available"}"},
        {:spaced, 9, live["note"]}
      ] ++
        bullets(m["guardrails"] || [], nil) ++
        bullets(m["notes"] || [], nil) ++
        bullets(report["limitations"] || [], nil)
    )
  end

  # ---------------------------------------------------------------- text helpers

  defp section(title, lines) do
    body = Enum.reject(lines, fn line -> empty_line?(line) end)

    if body == [] do
      []
    else
      [{:space}, {:bold, 12, title}] ++ Enum.map(body, &normalize_line/1)
    end
  end

  defp empty_line?({:text, _, text}), do: to_string(text) |> String.trim() == ""
  defp empty_line?({:bold, _, text}), do: to_string(text) |> String.trim() == ""
  defp empty_line?({:spaced, _, text}), do: text in [nil, ""] or String.trim(to_string(text)) == ""
  defp empty_line?(_), do: false

  defp normalize_line({:spaced, size, text}), do: {:text, size, text}
  defp normalize_line({:text, size, text}), do: {:text, size, to_string(text)}
  defp normalize_line({:bold, size, text}), do: {:bold, size, to_string(text)}
  defp normalize_line(other), do: other

  defp bullets([], _fallback), do: []

  defp bullets(items, fallback) do
    items = Enum.reject(items || [], &(&1 in [nil, ""]))

    if items == [] do
      if fallback, do: [{:text, 10, fallback}], else: []
    else
      Enum.map(items, fn item -> {:text, 10, "- #{item}"} end)
    end
  end

  defp username_text(o), do: o["login"] || o["username"] || "developer"

  defp human(key), do: key |> to_string() |> String.replace("_", " ")

  defp weight_percent(weight) when is_number(weight), do: "#{round(weight * 100)}%"
  defp weight_percent(_), do: "0%"

  defp date_text(nil), do: "unknown date"

  defp date_text(iso) when is_binary(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, dt, _} -> Calendar.strftime(dt, "%d %b %Y")
      _ -> iso
    end
  end

  defp date_text(other), do: to_string(other)

  defp short_money(n) when is_integer(n) and n >= 1_000_000 do
    m = n / 1_000_000
    if m == Float.round(m), do: "#{trunc(m)}m", else: "#{Float.round(m, 1)}m"
  end

  defp short_money(n) when is_integer(n) and n >= 1_000 do
    k = n / 1_000
    if k == Float.round(k), do: "#{trunc(k)}k", else: "#{Float.round(k, 1)}k"
  end

  defp short_money(n), do: to_string(n)

  defp wrap(text, style, size) do
    text
    |> to_string()
    |> ascii()
    |> String.split("\n")
    |> Enum.flat_map(fn raw -> wrap_words(String.trim(raw), chars_for(size)) end)
    |> Enum.map(fn line -> {style, size, line} end)
  end

  # Characters that fit across the full page width for this font size.
  defp chars_for(size) do
    trunc((@width - @margin * 2) / (size * @char_width))
  end

  defp wrap_words("", _limit), do: [""]

  defp wrap_words(text, limit) do
    words = String.split(text, ~r/\s+/, trim: true)

    {lines, current} =
      Enum.reduce(words, {[], ""}, fn word, {lines, current} ->
        cond do
          String.length(word) > limit ->
            pieces =
              word
              |> String.codepoints()
              |> Enum.chunk_every(limit)
              |> Enum.map(&Enum.join/1)

            {lines ++ close_line(current) ++ Enum.drop(pieces, -1), List.last(pieces) || ""}

          current == "" ->
            {lines, word}

          String.length(current) + 1 + String.length(word) <= limit ->
            {lines, current <> " " <> word}

          true ->
            {lines ++ [current], word}
        end
      end)

    lines ++ [current]
  end

  defp close_line(""), do: []
  defp close_line(line), do: [line]

  defp ascii(text) do
    text
    |> to_string()
    |> String.replace("₦", "NGN ")
    |> String.replace("€", "EUR ")
    |> String.replace("£", "GBP ")
    |> String.replace("–", "-")
    |> String.replace("—", "-")
    |> String.replace("·", "|")
    |> String.replace("’", "'")
    |> String.replace("‘", "'")
    |> String.replace("“", "\"")
    |> String.replace("”", "\"")
    |> String.replace("→", "->")
    |> String.replace("≥", ">=")
    |> String.replace("≤", "<=")
    |> String.replace("•", "-")
    |> String.replace("\u00A0", " ")
    |> String.to_charlist()
    |> Enum.map(fn c -> if c >= 32 and c <= 126, do: c, else: 63 end)
    |> List.to_string()
  end

  defp escape(text) do
    text
    |> String.replace("\\", "\\\\")
    |> String.replace("(", "\\(")
    |> String.replace(")", "\\)")
  end

  # ---------------------------------------------------------------- PDF builder

  defp build_pdf(pages) do
    n = length(pages)
    page_nums = for i <- 0..(n - 1), do: 5 + i * 2
    kids = Enum.map_join(page_nums, " ", fn num -> "#{num} 0 R" end)

    catalog = "<< /Type /Catalog /Pages 2 0 R >>"
    pages_obj = "<< /Type /Pages /Kids [#{kids}] /Count #{n} >>"
    f1 = "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>"
    f2 = "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>"

    page_objs =
      pages
      |> Enum.with_index()
      |> Enum.flat_map(fn {lines, i} ->
        page_num = 5 + i * 2
        content_num = page_num + 1
        stream = page_stream(lines)

        content =
          "<< /Length #{byte_size(stream)} >>\nstream\n" <> stream <> "\nendstream"

        page =
          "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 #{@width} #{@height}] " <>
            "/Resources << /Font << /F1 3 0 R /F2 4 0 R >> >> /Contents #{content_num} 0 R >>"

        [{page_num, page}, {content_num, content}]
      end)

    objects = [{1, catalog}, {2, pages_obj}, {3, f1}, {4, f2} | page_objs]
    assemble(objects, 4 + n * 2)
  end

  # Notebook-style page: light horizontal ruled lines and a green accent bar,
  # close to the valuation page look.
  defp page_background do
    rules =
      0..(@lines_per_page - 1)
      |> Enum.map(fn i ->
        y = @height - @margin - i * @line_height - 4
        "#{@margin} #{y} #{@width - @margin * 2} 0.5 re f\n"
      end)

    IO.iodata_to_binary([
      "q\n0.90 0.89 0.86 rg\n",
      rules,
      "0.10 0.38 0.30 rg\n#{@margin} #{@height - 30} #{@width - @margin * 2} 3 re f\nQ\n"
    ])
  end

  defp page_stream(lines) do
    {chunks, _y} =
      Enum.reduce(lines, {[], @height - @margin}, fn line, {acc, y} ->
        {style, size, text} =
          case line do
            {:space} -> {:text, 10, ""}
            :space -> {:text, 10, ""}
            other -> other
          end

        font = if style == :bold, do: "F2", else: "F1"
        color = if style == :bold and size >= 12, do: "0.10 0.38 0.30 rg", else: "0 g"

        cmd =
          "BT #{color} /#{font} #{size} Tf 1 0 0 1 #{@margin} #{y} Tm (#{escape(text)}) Tj ET\n"

        {[cmd | acc], y - @line_height}
      end)

    IO.iodata_to_binary([page_background(), Enum.reverse(chunks)])
  end

  defp assemble(objects, size) do
    header = "%PDF-1.4\n%" <> <<226, 227, 207, 211>> <> "\n"

    {pos, chunks, offsets} =
      Enum.reduce(objects, {byte_size(header), [], []}, fn {num, body}, {pos, cs, offs} ->
        chunk = "#{num} 0 obj\n" <> body <> "\nendobj\n"
        {pos + byte_size(chunk), [chunk | cs], [{num, pos} | offs]}
      end)

    xref_pos = pos
    offsets = Enum.sort(offsets)

    xref = [
      "xref\n0 #{size + 1}\n",
      "0000000000 65535 f \n"
      | Enum.map(offsets, fn {_num, off} -> "#{pad(off)} 00000 n \n" end)
    ]

    trailer =
      "trailer\n<< /Size #{size + 1} /Root 1 0 R >>\nstartxref\n#{xref_pos}\n%%EOF\n"

    IO.iodata_to_binary([header, Enum.reverse(chunks), xref, trailer])
  end

  defp pad(offset) do
    offset |> Integer.to_string() |> String.pad_leading(10, "0")
  end
end
