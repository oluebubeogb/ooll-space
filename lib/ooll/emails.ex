defmodule Ooll.Emails do
  @moduledoc "Transactional emails (sent over SMTP in production)."
  import Swoosh.Email
  alias Ooll.Notifications

  def from,
    do: Application.get_env(:ooll, :app)[:from_email] || {"ooll.space", "hello@ooll.space"}

  def notification_digest(user, kind, notifications) do
    subject =
      case {kind, length(notifications)} do
        {"dm", 1} -> "New message on ooll.space"
        {"dm", n} -> "#{n} new messages on ooll.space"
        {"join_request", 1} -> "Someone wants to join your project"
        {"join_request", n} -> "#{n} people want to join your projects"
        {"join_accepted", _} -> "You're in! Your join request was accepted"
        _ -> "Updates on ooll.space"
      end

    base = OollWeb.Endpoint.url()

    lines =
      Enum.map_join(notifications, "\n", fn n ->
        "• #{Notifications.text(n)}\n  #{base}#{n.url}"
      end)

    new()
    |> to({user.name || user.username, user.email})
    |> from(from())
    |> subject(subject)
    |> text_body("""
    Hi #{user.name || user.username},

    #{lines}

    Turn these emails off any time in your settings: #{base}/users/settings

    ooll.space
    """)
  end
end
