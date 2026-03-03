defmodule Flashi.Analytics.Event do
  @moduledoc """
  Raw analytics event storage for MVP.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "events" do
    field :event_type, :string
    field :properties, :map

    belongs_to :user, Flashi.Accounts.User

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end

  @spec changeset(struct(), map()) :: Ecto.Changeset.t()
  def changeset(event, attrs) do
    event
    |> cast(attrs, [:user_id, :event_type, :properties])
    |> validate_required([:event_type])
  end
end
