defmodule Flashi.Catalog.Listing do
  @moduledoc """
  Core listing record. The physical table is range-partitioned by `created_at`
  and the application uses UUIDs as logical identifiers.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Flashi.Catalog.Category
  alias Flashi.Types.MediaList

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @price_types [:fixed, :negotiable, :free]
  @conditions [:new, :like_new, :used, :for_parts]
  @statuses [:pending_moderation, :active, :flagged, :expired, :sold, :removed]

  schema "listings" do
    field :title, :string
    field :description, :string
    field :price, :integer
    field :price_type, Ecto.Enum, values: @price_types, default: :fixed
    field :condition, Ecto.Enum, values: @conditions
    field :currency, :string, default: "RUB"
    field :city, :string
    field :district, :string
    field :latitude, :decimal
    field :longitude, :decimal
    field :media, MediaList, default: []
    field :has_video, :boolean, default: false
    field :status, Ecto.Enum, values: @statuses, default: :pending_moderation
    field :moderation_result, :map
    field :moderation_risk_score, :decimal
    field :boosted, :boolean, default: false
    field :boosted_until, :utc_datetime_usec
    field :view_count, :integer, default: 0
    field :message_count, :integer, default: 0
    field :share_count, :integer, default: 0
    field :repost_count, :integer, default: 0
    field :open_report_count, :integer, virtual: true, default: 0
    field :open_appeal_count, :integer, virtual: true, default: 0
    field :approved_at, :utc_datetime_usec
    field :expires_at, :utc_datetime_usec

    belongs_to :user, Flashi.Accounts.User
    belongs_to :category, Category
    belongs_to :original_listing, __MODULE__

    timestamps(type: :utc_datetime_usec, inserted_at: :created_at)
  end

  @required_fields [:user_id, :category_id, :title, :description, :price, :condition, :city]
  @optional_fields [
    :price_type,
    :currency,
    :district,
    :latitude,
    :longitude,
    :media,
    :has_video,
    :status,
    :moderation_result,
    :moderation_risk_score,
    :boosted,
    :boosted_until,
    :view_count,
    :message_count,
    :share_count,
    :repost_count,
    :original_listing_id,
    :approved_at,
    :expires_at,
    :created_at,
    :updated_at
  ]

  @spec changeset(struct(), map()) :: Ecto.Changeset.t()
  def changeset(listing, attrs) do
    listing
    |> cast(attrs, @required_fields ++ @optional_fields)
    |> validate_required(@required_fields)
    |> validate_length(:title, max: 250)
    |> validate_length(:description, max: 2_500)
    |> validate_number(:price, greater_than_or_equal_to: 0)
  end
end
