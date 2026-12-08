defmodule Ooll.Genres.Classifier do
  @moduledoc """
  Pluggable genre classifier. Input is a map of weighted text sources; output is
  a ranked list of `{genre_slug, score}` with scores in 0..1.

  * `Ooll.Genres.Classifier.Keyword` - built-in TF-IDF-style keyword baseline.
  * `Ooll.Genres.Classifier.LLM` - any OpenAI-compatible endpoint (env vars),
    falling back to the baseline on any error.
  """

  @type doc :: %{required(:sources) => [{String.t(), number()}]}
  @callback classify(doc(), taxonomy :: list()) ::
              {:ok, [{String.t(), float()}]} | {:error, any()}

  def classify(doc, taxonomy) do
    llm = Application.get_env(:ooll, :llm, [])

    if llm[:enabled] do
      case Ooll.Genres.Classifier.LLM.classify(doc, taxonomy) do
        {:ok, [_ | _] = res} -> {:ok, res}
        _ -> Ooll.Genres.Classifier.Keyword.classify(doc, taxonomy)
      end
    else
      Ooll.Genres.Classifier.Keyword.classify(doc, taxonomy)
    end
  end
end

defmodule Ooll.Genres.Classifier.Keyword do
  @moduledoc """
  Keyword baseline: weighted term frequency x inverse "genre frequency" of the
  keyword, squashed to 0..1. Up to 3 genres within 30% of the best score.
  """
  @behaviour Ooll.Genres.Classifier

  @max_genres 3
  @min_score 0.18

  @impl true
  def classify(%{sources: sources}, taxonomy) do
    tf = term_frequencies(sources)
    g = max(length(taxonomy), 1)

    df =
      taxonomy
      |> Enum.flat_map(fn {_slug, kws} -> Enum.uniq(kws) end)
      |> Enum.frequencies()

    scored =
      taxonomy
      |> Enum.map(fn {slug, kws} ->
        raw =
          kws
          |> Enum.uniq()
          |> Enum.reduce(0.0, fn kw, acc ->
            case Map.get(tf, kw) do
              nil -> acc
              w -> acc + :math.log(1 + w) * :math.log(1 + g / Map.get(df, kw, 1))
            end
          end)

        {slug, raw / (raw + 4.0)}
      end)
      |> Enum.filter(fn {_s, sc} -> sc > 0 end)
      |> Enum.sort_by(&elem(&1, 1), :desc)

    result =
      case scored do
        [{_, top} | _] when top >= @min_score ->
          scored
          |> Enum.filter(fn {_, sc} -> sc >= top * 0.3 and sc >= @min_score end)
          |> Enum.take(@max_genres)

        _ ->
          [{"other", 0.5}]
      end

    {:ok, Enum.map(result, fn {s, sc} -> {s, Float.round(sc, 4)} end)}
  end

  @doc false
  def term_frequencies(sources) do
    Enum.reduce(sources, %{}, fn {text, weight}, acc ->
      text
      |> tokenize()
      |> Enum.reduce(acc, fn tok, acc -> Map.update(acc, tok, weight, &(&1 + weight)) end)
    end)
  end

  @doc false
  def tokenize(nil), do: []

  def tokenize(text) do
    text
    |> String.downcase()
    |> String.replace(~r/[^\p{L}\p{N}\-]+/u, " ")
    |> String.split(" ", trim: true)
    |> Enum.flat_map(fn tok ->
      # "m-pesa" counts as itself; "last-mile" too; also count its parts
      if String.contains?(tok, "-"), do: [tok | String.split(tok, "-", trim: true)], else: [tok]
    end)
  end
end

defmodule Ooll.Genres.Classifier.LLM do
  @moduledoc "OpenAI-compatible chat-completions classifier. Configure LLM_* env vars."
  @behaviour Ooll.Genres.Classifier
  require Logger

  @impl true
  def classify(%{sources: sources}, taxonomy) do
    cfg = Application.get_env(:ooll, :llm, [])
    slugs = Enum.map(taxonomy, &elem(&1, 0))

    text =
      sources
      |> Enum.sort_by(&elem(&1, 1), :desc)
      |> Enum.map_join("\n\n", &elem(&1, 0))
      |> String.slice(0, 6000)

    body = %{
      model: cfg[:model],
      temperature: 0,
      response_format: %{type: "json_object"},
      messages: [
        %{
          role: "system",
          content:
            "You label startup and business ideas with genres. Allowed genre slugs: " <>
              Enum.join(slugs, ", ") <>
              ". Reply with JSON {\"genres\": [{\"slug\": string, \"score\": number 0..1}]}, at most 3, best first."
        },
        %{role: "user", content: text}
      ]
    }

    with {:ok, %{status: 200, body: resp}} <-
           Req.post(String.trim_trailing(cfg[:base_url], "/") <> "/chat/completions",
             json: body,
             auth: {:bearer, cfg[:api_key]},
             receive_timeout: 20_000,
             retry: false
           ),
         content when is_binary(content) <-
           get_in(resp, ["choices", Access.at(0), "message", "content"]),
         {:ok, %{"genres" => list}} <- Jason.decode(content) do
      res =
        for %{"slug" => s, "score" => sc} <- list, s in slugs, is_number(sc) do
          {s, sc |> max(0) |> min(1) |> Kernel.*(1.0)}
        end
        |> Enum.uniq_by(&elem(&1, 0))
        |> Enum.take(3)

      {:ok, res}
    else
      other ->
        Logger.warning("LLM classifier failed: #{inspect(other) |> String.slice(0, 300)}")
        {:error, :llm_failed}
    end
  end
end
