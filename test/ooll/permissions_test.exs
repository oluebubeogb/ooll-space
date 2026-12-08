defmodule Ooll.PermissionsTest do
  use Ooll.DataCase, async: true

  import Ooll.AccountsFixtures
  import Ooll.DomainFixtures
  alias Ooll.{Inputs, Messages, Projects, Spaces, Threads}

  setup do
    owner = user_fixture()
    project = project_fixture(owner)

    %{
      owner: owner,
      project: project,
      stranger: user_fixture(),
      admin: user_fixture(%{}) |> admin()
    }
  end

  defp admin(u) do
    {:ok, u} = Ooll.Accounts.admin_update(u, %{is_admin: true})
    u
  end

  test "only the owner or an admin edits a project", %{
    owner: o,
    project: p,
    stranger: s,
    admin: a
  } do
    assert Projects.can_edit?(p, o)
    assert Projects.can_edit?(p, a)
    refute Projects.can_edit?(p, s)
    refute Projects.can_edit?(p, nil)
  end

  test "author roles: owner, contributor after accepted request, community", c do
    %{owner: o, project: p, stranger: s} = c
    assert input_fixture(o, p).author_role == "owner"
    assert input_fixture(s, p).author_role == "community"

    {:ok, req} = Projects.request_to_join(p, s, %{message: "I can help"})
    assert {:error, _} = Projects.decide_request(s, req, :accept)
    {:ok, _} = Projects.decide_request(o, req, :accept)
    assert input_fixture(s, p).author_role == "contributor"
  end

  test "inputs and comments are edited by their author or an admin", c do
    %{owner: o, project: p, stranger: s, admin: a} = c
    i = input_fixture(o, p)
    assert Inputs.can_edit?(i, o)
    assert Inputs.can_edit?(i, a)
    refute Inputs.can_edit?(i, s)

    cm = comment_fixture(s, i)
    assert Threads.can_edit?(cm, s)
    refute Threads.can_edit?(cm, o)
  end

  test "replies must belong to the same input", %{owner: o, project: p} do
    i1 = input_fixture(o, p)
    i2 = input_fixture(o, p)
    c = comment_fixture(o, i1)
    assert {:error, :bad_parent} = Threads.create_comment(o, i2, c.id, %{"body" => "x"})
  end

  test "private spaces are readable by members only", %{owner: o, stranger: s} do
    {:ok, space} = Spaces.create_space(o, %{name: "Harth Team", visibility: "private"})
    assert Spaces.can_read?(space, o)
    assert Spaces.admin?(space, o)
    refute Spaces.can_read?(space, s)
    refute Spaces.admin?(space, s)

    {:ok, public} = Spaces.create_space(o, %{name: "Open Builders", visibility: "public"})
    assert Spaces.can_read?(public, s)
  end

  test "DMs are visible to the two participants only", %{owner: o, stranger: s} do
    {:ok, conv} = Messages.get_or_create_conversation(o, s)
    assert Messages.get_conversation(conv.id, o)
    assert Messages.get_conversation(conv.id, s)
    refute Messages.get_conversation(conv.id, user_fixture())
  end
end
