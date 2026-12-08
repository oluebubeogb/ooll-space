defmodule Ooll.Messages.Conversation do
  @moduledoc "A 1:1 DM conversation. user_a_id < user_b_id is enforced."
  use Ecto.Schema

  schema "conversations" do
    belongs_to :user_a, Ooll.Accounts.User
    belongs_to :user_b, Ooll.Accounts.User
    field :last_message_at, :utc_datetime
    field :last_message_preview, :string
    field :unread, :integer, virtual: true, default: 0
    field :other, :any, virtual: true
    timestamps(type: :utc_datetime)
  end
end

defmodule Ooll.Messages.DirectMessage do
  @moduledoc false
  use Ecto.Schema

  schema "direct_messages" do
    belongs_to :conversation, Ooll.Messages.Conversation
    belongs_to :sender, Ooll.Accounts.User
    field :body, :string, default: ""
    belongs_to :shared_input, Ooll.Inputs.Input
    field :read_at, :utc_datetime
    timestamps(type: :utc_datetime)
  end
end
