defmodule Flashi.Trust.Deal do
  @moduledoc """
  Lightweight deal record linking a seller, buyer, listing, and conversation.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @statuses [:pending_buyer_confirmation, :confirmed, :unverified]

  schema "deals" do
    field :status, Ecto.Enum, values: @statuses, default: :pending_buyer_confirmation
    field :seller_marked_sold_at, :utc_datetime_usec
    field :buyer_reminded_at, :utc_datetime_usec
    field :buyer_confirmed_at, :utc_datetime_usec
    field :confirmed_at, :utc_datetime_usec
    field :buyer_rating, :integer
    field :buyer_review, :string
    field :buyer_rated_at, :utc_datetime_usec

    belongs_to :listing, Flashi.Catalog.Listing
    belongs_to :conversation, Flashi.Messaging.Conversation
    belongs_to :seller, Flashi.Accounts.User
    belongs_to :buyer, Flashi.Accounts.User

    timestamps(type: :utc_datetime_usec)
  end

  @required_fields [:listing_id, :conversation_id, :seller_id, :buyer_id]
  @optional_fields [
    :status,
    :seller_marked_sold_at,
    :buyer_reminded_at,
    :buyer_confirmed_at,
    :confirmed_at,
    :buyer_rating,
    :buyer_review,
    :buyer_rated_at
  ]

  @spec changeset(struct(), map()) :: Ecto.Changeset.t()
  def changeset(deal, attrs) do
    deal
    |> cast(attrs, @required_fields ++ @optional_fields)
    |> validate_required(@required_fields)
    |> foreign_key_constraint(:conversation_id)
    |> foreign_key_constraint(:seller_id)
    |> foreign_key_constraint(:buyer_id)
    |> unique_constraint(:conversation_id)
    |> unique_constraint(:listing_id)
  end
end
