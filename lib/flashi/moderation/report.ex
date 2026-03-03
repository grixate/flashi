defmodule Flashi.Moderation.Report do
  @moduledoc """
  User-submitted abuse report for a listing.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @reasons [:spam, :scam, :prohibited, :offensive, :other]
  @statuses [:open, :resolved, :dismissed]

  schema "reports" do
    field :listing_id, :binary_id
    field :reason, Ecto.Enum, values: @reasons
    field :details, :string
    field :status, Ecto.Enum, values: @statuses, default: :open
    field :resolved_at, :utc_datetime_usec

    belongs_to :listing, Flashi.Catalog.Listing,
      define_field: false,
      foreign_key: :listing_id,
      references: :id,
      type: :binary_id

    belongs_to :reporter, Flashi.Accounts.User, foreign_key: :reporter_user_id
    belongs_to :target_user, Flashi.Accounts.User
    belongs_to :resolved_by_admin, Flashi.Accounts.User

    timestamps(type: :utc_datetime_usec)
  end

  @required_fields [:listing_id, :reporter_user_id, :target_user_id, :reason]
  @optional_fields [:details, :status, :resolved_by_admin_id, :resolved_at]

  @spec changeset(struct(), map()) :: Ecto.Changeset.t()
  def changeset(report, attrs) do
    report
    |> cast(attrs, @required_fields ++ @optional_fields)
    |> validate_required(@required_fields)
    |> validate_length(:details, max: 1_000)
  end
end
