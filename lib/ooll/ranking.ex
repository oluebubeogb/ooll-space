defmodule Ooll.Ranking do
  @moduledoc """
  Trending score: likes with time decay.

  We use a log-scaled, time-anchored "hot" score (the same family as Reddit's):

      hot = sign(s) * log10(max(|s|, 1)) + (posted_at - epoch) / 45_000

  where `s = likes - dislikes + 0.5 * comments`. Because the time term only
  depends on when the item was posted, the score never needs to be recomputed
  as time passes: newer items naturally outrank older ones unless the older one
  has ~10x the net likes per 12.5 hours of age. That keeps "Trending" cheap and
  keyset-paginable at any scale.
  """

  @epoch 1_700_000_000
  @period 45_000

  def hot(likes, dislikes, comments \\ 0, %DateTime{} = posted_at) do
    s = likes - dislikes + comments * 0.5
    order = :math.log10(max(abs(s), 1))
    sign = if s > 0, do: 1, else: if(s < 0, do: -1, else: 0)
    seconds = DateTime.to_unix(posted_at) - @epoch
    Float.round(sign * order + seconds / @period, 7)
  end

  @doc "Affinity half-life in seconds (14 days)."
  def half_life, do: 14 * 86_400

  @doc "Exponential decay of an affinity score after `seconds`."
  def decay(score, seconds) when seconds <= 0, do: score
  def decay(score, seconds), do: score * :math.exp(-:math.log(2) * seconds / half_life())

  @doc "Weights for the signals that build affinity."
  def weight(:view), do: 1.0
  def weight(:react), do: 2.0
  def weight(:comment), do: 3.0
  def weight(:input), do: 5.0
  def weight(:space_visit), do: 1.0
  def weight(:space_message), do: 2.0
end
