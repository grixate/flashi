defmodule Flashi.Accounts.User do
  @moduledoc """
  Primary user record for buyers, sellers, and admins.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "users" do
    field :vk_id, :integer
    field :email, :string
    field :display_name, :string
    field :first_name, :string
    field :last_name, :string
    field :avatar_url, :string
    field :phone, :string
    field :city, :string, default: "moscow"
    field :district, :string
    field :role, Ecto.Enum, values: [:user, :admin], default: :user
    field :banned, :boolean, default: false
    field :deal_count, :integer, default: 0
    field :verified_deal_count, :integer, default: 0
    field :average_rating, :decimal
    field :listing_count, :integer, default: 0
    field :last_active_at, :utc_datetime_usec
    field :theme, Ecto.Enum, values: [:dark, :light], default: :dark

    field :notification_preferences, :map,
      default: %{
        "messages" => %{"enabled" => true, "muted" => false},
        "listing_updates" => %{"enabled" => true},
        "deal_updates" => %{"enabled" => true},
        "saved_searches" => %{"enabled" => true},
        "seller_follows" => %{"enabled" => true},
        "marketing" => %{"enabled" => false}
      }

    timestamps(type: :utc_datetime_usec)
  end

  @required_fields [:display_name, :city]
  @optional_fields [
    :vk_id,
    :email,
    :first_name,
    :last_name,
    :avatar_url,
    :phone,
    :district,
    :role,
    :banned,
    :deal_count,
    :verified_deal_count,
    :average_rating,
    :listing_count,
    :last_active_at,
    :theme,
    :notification_preferences
  ]

  @spec changeset(struct(), map()) :: Ecto.Changeset.t()
  def changeset(user, attrs) do
    user
    |> cast(attrs, @required_fields ++ @optional_fields)
    |> validate_required(@required_fields)
    |> unique_constraint(:email)
    |> unique_constraint(:vk_id)
  end
end
