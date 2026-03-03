defmodule Flashi.Notifications.SavedSearch do
  @moduledoc """
  Persisted saved query used for match notifications.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "saved_searches" do
    field :query, :string
    field :city, :string, default: "moscow"

    belongs_to :user, Flashi.Accounts.User

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end

  @spec changeset(struct(), map()) :: Ecto.Changeset.t()
  def changeset(saved_search, attrs) do
    saved_search
    |> cast(attrs, [:user_id, :query, :city])
    |> update_change(:query, &String.trim/1)
    |> update_change(:city, &String.trim/1)
    |> validate_required([:user_id, :query, :city])
    |> validate_length(:query, min: 2, max: 160)
    |> foreign_key_constraint(:user_id)
    |> unique_constraint([:user_id, :query, :city])
  end
end
