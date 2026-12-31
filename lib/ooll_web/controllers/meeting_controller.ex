defmodule OollWeb.MeetingController do
  @moduledoc "Small JSON-free endpoints for live meeting state outside the meeting page."
  use OollWeb, :controller

  alias Ooll.Meetings
  alias Ooll.Meetings.Participant

  @doc "Called by the call dock when a user leaves audio from another page."
  def leave(conn, %{"code" => code}) do
    user = conn.assigns.current_scope && conn.assigns.current_scope.user
    meeting = Meetings.get_by_code(code)

    if user && meeting && Meetings.can_join_meeting?(meeting, user) do
      Participant.leave(meeting.id, user.id)
    end

    send_resp(conn, 204, "")
  end
end
