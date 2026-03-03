defmodule Flashi.Moderation.Appeal do
  @moduledoc """
  Seller-submitted appeal for a moderated listing.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @statuses [:open, :approved, :rejected]

  schema "appeals" do
    field :listing_id, :binary_id
    field :reason, :string
    field :status, Ecto.Enum, values: @statuses, default: :open
    field :resolved_at, :utc_datetime_usec

    belongs_to :listing, Flashi.Catalog.Listing,
      define_field: false,
      foreign_key: :listing_id,
      references: :id,
      type: :binary_id

    belongs_to :user, Flashi.Accounts.User
    belongs_to :resolved_by_admin, Flashi.Accounts.User

    timestamps(type: :utc_datetime_usec)
  end

  @required_fields [:listing_id, :user_id, :reason]
  @optional_fields [:status, :resolved_by_admin_id, :resolved_at]

  @spec changeset(struct(), map()) :: Ecto.Changeset.t()
  def changeset(appeal, attrs) do
    appeal
    |> cast(attrs, @required_fields ++ @optional_fields)
    |> validate_required(@required_fields)
    |> validate_length(:reason, min: 12, max: 1_000)
  end
end
