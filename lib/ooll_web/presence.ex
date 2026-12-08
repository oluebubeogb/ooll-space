defmodule OollWeb.Presence do
  @moduledoc "Who is online in Spaces and DMs."
  use Phoenix.Presence, otp_app: :ooll, pubsub_server: Ooll.PubSub
end
