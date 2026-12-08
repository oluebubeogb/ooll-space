defmodule Ooll.RankingTest do
  use ExUnit.Case, async: true
  alias Ooll.Ranking

  @t ~U[2026-12-01 12:00:00Z]

  test "more net votes rank higher at the same time" do
    assert Ranking.hot(100, 0, 0, @t) > Ranking.hot(10, 0, 0, @t)
    assert Ranking.hot(10, 0, 0, @t) > Ranking.hot(10, 9, 0, @t)
  end

  test "net negative items sink below neutral ones" do
    assert Ranking.hot(0, 20, 0, @t) < Ranking.hot(0, 0, 0, @t)
  end

  test "votes are log scaled: 10x the votes is worth about 12.5 hours" do
    later = DateTime.add(@t, 45_000, :second)
    assert_in_delta Ranking.hot(100, 0, 0, @t), Ranking.hot(10, 0, 0, later), 0.05
  end

  test "newer beats older with equal votes" do
    assert Ranking.hot(5, 0, 0, DateTime.add(@t, 3600, :second)) > Ranking.hot(5, 0, 0, @t)
  end

  test "affinity decays with a 14 day half life" do
    assert Ranking.half_life() == 14 * 24 * 3600
    assert_in_delta Ranking.decay(8.0, Ranking.half_life()), 4.0, 1.0e-9
    assert Ranking.decay(8.0, 0) == 8.0
  end
end
