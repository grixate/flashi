defmodule Flashi.Messaging.Message do
  @moduledoc """
  Persisted message inside a conversation thread.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "messages" do
    field :body, :string
    field :read_at, :utc_datetime_usec

    belongs_to :conversation, Flashi.Messaging.Conversation
    belongs_to :sender, Flashi.Accounts.User

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end

  @spec changeset(struct(), map()) :: Ecto.Changeset.t()
  def changeset(message, attrs) do
    message
    |> cast(attrs, [:conversation_id, :sender_id, :body, :read_at])
    |> validate_required([:conversation_id, :sender_id, :body])
    |> update_change(:body, &String.trim/1)
    |> validate_length(:body, min: 1, max: 2_000)
    |> foreign_key_constraint(:conversation_id)
    |> foreign_key_constraint(:sender_id)
  end
end
