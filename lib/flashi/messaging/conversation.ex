defmodule Flashi.Messaging.Conversation do
  @moduledoc """
  A buyer/seller conversation scoped to a listing.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Flashi.Catalog.Listing
  alias Flashi.Messaging.Message

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @statuses [:open, :closed]

  schema "conversations" do
    field :status, Ecto.Enum, values: @statuses, default: :open
    field :last_message_preview, :string
    field :last_message_at, :utc_datetime_usec
    field :buyer_last_read_at, :utc_datetime_usec
    field :seller_last_read_at, :utc_datetime_usec

    belongs_to :listing, Listing
    belongs_to :buyer, Flashi.Accounts.User
    belongs_to :seller, Flashi.Accounts.User

    has_many :messages, Message

    timestamps(type: :utc_datetime_usec)
  end

  @required_fields [:listing_id, :buyer_id, :seller_id]
  @optional_fields [
    :status,
    :last_message_preview,
    :last_message_at,
    :buyer_last_read_at,
    :seller_last_read_at
  ]

  @spec changeset(struct(), map()) :: Ecto.Changeset.t()
  def changeset(conversation, attrs) do
    conversation
    |> cast(attrs, @required_fields ++ @optional_fields)
    |> validate_required(@required_fields)
    |> validate_length(:last_message_preview, max: 280)
    |> foreign_key_constraint(:buyer_id)
    |> foreign_key_constraint(:seller_id)
    |> unique_constraint([:listing_id, :buyer_id])
  end
end
