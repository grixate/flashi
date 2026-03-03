defmodule Flashi.Billing.Payment do
  @moduledoc """
  Persisted payment attempt for listing boosts.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @kinds [:boost_6h, :boost_lifetime]
  @statuses [:pending, :succeeded, :failed, :canceled]

  schema "payments" do
    field :kind, Ecto.Enum, values: @kinds
    field :status, Ecto.Enum, values: @statuses, default: :pending
    field :provider, :string, default: "yookassa"
    field :provider_payment_id, :string
    field :amount, :integer
    field :currency, :string, default: "RUB"
    field :checkout_url, :string
    field :raw_payload, :map
    field :confirmed_at, :utc_datetime_usec

    belongs_to :user, Flashi.Accounts.User
    belongs_to :listing, Flashi.Catalog.Listing

    timestamps(type: :utc_datetime_usec)
  end

  @required_fields [
    :user_id,
    :listing_id,
    :kind,
    :status,
    :provider,
    :provider_payment_id,
    :amount
  ]
  @optional_fields [:currency, :checkout_url, :raw_payload, :confirmed_at]

  @spec changeset(struct(), map()) :: Ecto.Changeset.t()
  def changeset(payment, attrs) do
    payment
    |> cast(attrs, @required_fields ++ @optional_fields)
    |> validate_required(@required_fields)
    |> validate_number(:amount, greater_than: 0)
    |> validate_length(:provider_payment_id, min: 8, max: 128)
  end
end
