defmodule Ooll.ShortIdTest do
  use Ooll.DataCase, async: true

  import Ooll.AccountsFixtures
  import Ooll.DomainFixtures
  alias Ooll.{Inputs, ShortId}

  test "generated ids are 8 chars, lowercase alphanumeric, with a letter and a digit" do
    for _ <- 1..500 do
      id = ShortId.generate()
      assert id =~ ~r/^[a-z0-9]{8}$/
      assert id =~ ~r/[0-9]/
      assert id =~ ~r/[a-z]/
      assert ShortId.valid?(id)
    end
  end

  test "app paths and malformed ids are never valid" do
    refute ShortId.valid?("settings")
    refute ShortId.valid?("discover")
    refute ShortId.valid?("abcdefgh")
    refute ShortId.valid?("12345678")
    refute ShortId.valid?("98UEH2XW")
    refute ShortId.valid?("98ueh2x")
    refute ShortId.valid?(nil)
    assert ShortId.valid?("98ueh2xw")
  end

  test "every input gets a unique short id that resolves back to it" do
    owner = user_fixture()
    project = project_fixture(owner)
    inputs = for _ <- 1..20, do: input_fixture(owner, project)
    ids = Enum.map(inputs, & &1.short_id)
    assert length(Enum.uniq(ids)) == 20
    [first | _] = inputs
    assert Inputs.get_by_short_id(first.short_id).id == first.id
    assert Inputs.get_by_short_id("zzzz9999") == nil
  end

  test "short links in pasted text resolve to the shared input" do
    owner = user_fixture()
    input = input_fixture(owner, project_fixture(owner))
    assert Inputs.detect_short_link("see ooll.space/#{input.short_id} for the thread") == input.id
    assert Inputs.detect_short_link("https://ooll.space/#{input.short_id}") == input.id
    assert Inputs.detect_short_link("ooll.space/zz99zz99 is not real") == nil
    assert Inputs.detect_short_link("no link here") == nil
  end
end
