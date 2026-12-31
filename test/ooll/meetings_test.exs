defmodule Ooll.MeetingsTest do
  use Ooll.DataCase, async: false

  import Ooll.AccountsFixtures
  import Ooll.DomainFixtures

  alias Ooll.{Meetings, Spaces}

  setup do
    owner = user_fixture()
    member = user_fixture()

    {:ok, space} = Spaces.create_space(owner, %{name: "Meet Space", visibility: "public"})
    {:ok, _} = Spaces.join(space, member)
    space = Spaces.get_space_by_slug(space.slug)

    %{owner: owner, member: member, space: space}
  end

  test "only starter roles can start a meeting", %{owner: owner, member: member, space: space} do
    assert Meetings.can_start_meeting?(space, owner)
    refute Meetings.can_start_meeting?(space, member)

    assert {:ok, meeting} = Meetings.create_instant(space, owner, %{"title" => "Standup"})
    assert meeting.status == "live"
    assert {:error, :forbidden} = Meetings.create_instant(space, member, %{})
  end

  test "manual scheduled meeting waits, then a permitted role starts it", %{
    owner: owner,
    member: member,
    space: space
  } do
    at = DateTime.utc_now(:second) |> DateTime.add(3600, :second)

    assert {:ok, meeting} =
             Meetings.schedule(space, owner, %{
               "title" => "Plan",
               "scheduled_at" => DateTime.to_iso8601(at),
               "start_mode" => "manual"
             })

    assert meeting.status == "scheduled"
    assert :ok = Meetings.scheduled_tick(meeting)

    waiting = Meetings.get!(meeting.id)
    assert waiting.status == "waiting"

    assert {:error, :forbidden} = Meetings.start_meeting(waiting, member)
    assert {:ok, live} = Meetings.start_meeting(waiting, owner)
    assert live.status == "live"
    assert {:ok, ended} = Meetings.end_meeting(live, owner)
    assert ended.status == "ended"
  end

  test "auto scheduled meeting goes live on tick", %{owner: owner, space: space} do
    at = DateTime.utc_now(:second) |> DateTime.add(3600, :second)

    assert {:ok, meeting} =
             Meetings.schedule(space, owner, %{
               "title" => "Auto",
               "scheduled_at" => DateTime.to_iso8601(at),
               "start_mode" => "auto"
             })

    assert :ok = Meetings.scheduled_tick(meeting)
    assert Meetings.get!(meeting.id).status == "live"
  end

  test "members can share, focus and unshare an Input in a live meeting", %{
    owner: owner,
    member: member,
    space: space
  } do
    project = project_fixture(owner)
    input = input_fixture(owner, project)
    assert {:ok, meeting} = Meetings.create_instant(space, owner, %{"title" => "Demo"})

    assert {:ok, share, _input} = Meetings.share_input(meeting, member, input.id)
    assert {:ok, focused} = Meetings.focus_input(meeting, owner, share.id)
    assert focused.focused

    shares = Meetings.list_shares(meeting)
    assert length(Enum.filter(shares, & &1.focused)) == 1
    assert :ok = Meetings.unshare_input(meeting, owner, share.id)
    assert Meetings.list_shares(meeting) == []
  end

  test "LiveKit token is issued only for active members when configured", %{
    owner: owner,
    member: member,
    space: space
  } do
    prev = Application.get_env(:ooll, :livekit)

    on_exit(fn -> Application.put_env(:ooll, :livekit, prev) end)

    Application.put_env(:ooll, :livekit,
      url: "wss://livekit.test",
      api_key: "devkey",
      api_secret: "secret-key-for-tests",
      room_prefix: "ooll"
    )

    assert {:ok, meeting} = Meetings.create_instant(space, owner, %{"title" => "Call"})
    assert {:ok, token} = Meetings.token(meeting, member)

    [header, payload, _sig] = String.split(token, ".")
    {:ok, header_json} = Base.url_decode64(header, padding: false)
    assert {:ok, %{"alg" => "HS256"}} = Jason.decode(header_json)
    {:ok, payload_json} = Base.url_decode64(payload, padding: false)
    assert {:ok, claims} = Jason.decode(payload_json)
    assert claims["video"]["room"] == meeting.livekit_room_name
    assert claims["video"]["roomJoin"] == true

    stranger = user_fixture()
    assert {:error, :forbidden} = Meetings.token(meeting, stranger)
  end
end
