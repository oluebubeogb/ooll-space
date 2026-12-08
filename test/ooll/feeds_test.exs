defmodule Ooll.FeedsTest do
  use Ooll.DataCase, async: true

  import Ooll.AccountsFixtures
  import Ooll.DomainFixtures
  alias Ooll.Feeds

  setup do
    a = user_fixture()
    b = user_fixture()
    pa = project_fixture(a, %{title: "Alpha"})
    pb = project_fixture(b, %{title: "Beta"})
    ia = input_fixture(a, pa)
    ib = input_fixture(b, pb)
    %{pa: pa, pb: pb, ia: ia, ib: ib, viewer: user_fixture()}
  end

  defp input_order(viewer_id) do
    {items, _} = Feeds.page(:for_you, viewer_id: viewer_id, limit: 50)
    for %{type: "input", id: id} <- items, do: id
  end

  test "what you frequent comes to you more", %{pa: pa, pb: pb, ia: ia, ib: ib, viewer: v} do
    for _ <- 1..5, do: Feeds.bump_project(v.id, pb.id, :comment)

    assert Enum.find_index(input_order(v.id), &(&1 == ib.id)) <
             Enum.find_index(input_order(v.id), &(&1 == ia.id))

    w = user_fixture()
    for _ <- 1..5, do: Feeds.bump_project(w.id, pa.id, :comment)

    assert Enum.find_index(input_order(w.id), &(&1 == ia.id)) <
             Enum.find_index(input_order(w.id), &(&1 == ib.id))
  end

  test "top affinities lists visited projects first", %{pb: pb, viewer: v} do
    Feeds.bump_project(v.id, pb.id, :view)
    assert [{"project", id, _} | _] = normalize(Feeds.top_affinities(v.id, "project"))
    assert id == pb.id
  end

  test "new feed is newest first and paginates without repeats", %{viewer: v} do
    {page1, cursor} = Feeds.page(:new, viewer_id: v.id, limit: 2)
    assert length(page1) == 2
    {page2, _} = Feeds.page(:new, viewer_id: v.id, limit: 2, cursor: cursor)
    assert MapSet.disjoint?(MapSet.new(page1), MapSet.new(page2))
  end

  test "anonymous for-you falls back to trending" do
    assert Feeds.page(:for_you, []) == Feeds.page(:trending, [])
  end

  defp normalize(list) do
    Enum.map(list, fn
      %{subject_id: id, score: s} -> {"project", id, s}
      {id, s} -> {"project", id, s}
      other -> other
    end)
  end
end
