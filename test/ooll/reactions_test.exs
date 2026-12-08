defmodule Ooll.ReactionsTest do
  use Ooll.DataCase, async: true

  import Ooll.AccountsFixtures
  import Ooll.DomainFixtures
  alias Ooll.{Reactions, Repo}
  alias Ooll.Reactions.Reaction

  setup do
    owner = user_fixture()
    project = project_fixture(owner)

    %{
      owner: owner,
      project: project,
      input: input_fixture(owner, project),
      viewer: user_fixture()
    }
  end

  defp counts(schema, id) do
    s = Repo.get!(schema, id)
    {s.likes_count, s.dislikes_count}
  end

  test "+ then - switches; never both", %{input: input, viewer: v} do
    assert {:ok, %{state: 1, likes: 1, dislikes: 0}} = Reactions.toggle(v, "input", input.id, 1)
    assert {:ok, %{state: -1, likes: 0, dislikes: 1}} = Reactions.toggle(v, "input", input.id, -1)
    assert counts(Ooll.Inputs.Input, input.id) == {0, 1}
    assert Repo.aggregate(from(r in Reaction, where: r.user_id == ^v.id), :count) == 1
  end

  test "same value twice clears it", %{project: p, viewer: v} do
    {:ok, _} = Reactions.toggle(v, "project", p.id, 1)
    assert {:ok, %{state: nil, likes: 0, dislikes: 0}} = Reactions.toggle(v, "project", p.id, 1)
    assert counts(Ooll.Projects.Project, p.id) == {0, 0}
  end

  test "counts add up across accounts", %{input: input, viewer: v} do
    others = for _ <- 1..3, do: user_fixture()
    for u <- others, do: {:ok, _} = Reactions.toggle(u, "input", input.id, 1)
    {:ok, _} = Reactions.toggle(v, "input", input.id, -1)
    assert counts(Ooll.Inputs.Input, input.id) == {3, 1}
  end

  test "the database refuses a second reaction row", %{input: input, viewer: v} do
    {:ok, _} = Reactions.toggle(v, "input", input.id, 1)

    assert_raise Ecto.ConstraintError, fn ->
      Repo.insert!(%Reaction{
        user_id: v.id,
        subject_type: "input",
        subject_id: input.id,
        value: -1
      })
    end
  end

  test "rejects unknown values and subjects", %{input: input, viewer: v} do
    assert_raise FunctionClauseError, fn -> Reactions.toggle(v, "input", input.id, 2) end
    assert {:error, :not_found} = Reactions.toggle(v, "input", -1, 1)
  end

  test "broadcasts live counts", %{input: input, viewer: v} do
    Reactions.subscribe("input", input.id)
    {:ok, _} = Reactions.toggle(v, "input", input.id, 1)
    assert_receive {:counts, "input", id, %{likes: 1}} when id == input.id
  end

  test "comments can be reacted to", %{owner: o, input: input, viewer: v} do
    c = comment_fixture(o, input)
    assert {:ok, %{likes: 1}} = Reactions.toggle(v, "comment", c.id, 1)
  end
end
