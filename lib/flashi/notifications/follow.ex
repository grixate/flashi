defmodule Flashi.Notifications.Follow do
  @moduledoc """
  Seller follow relationship used for re-engagement notifications.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "follows" do
    belongs_to :follower, Flashi.Accounts.User
    belongs_to :seller, Flashi.Accounts.User

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end

  @spec changeset(struct(), map()) :: Ecto.Changeset.t()
  def changeset(follow, attrs) do
    follow
    |> cast(attrs, [:follower_id, :seller_id])
    |> validate_required([:follower_id, :seller_id])
    |> foreign_key_constraint(:follower_id)
    |> foreign_key_constraint(:seller_id)
    |> unique_constraint([:follower_id, :seller_id])
  end
end
