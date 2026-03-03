defmodule Flashi.Notifications.Notification do
  @moduledoc """
  Persisted in-app notification for the notification center.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @types [
    :new_interest,
    :new_message,
    :listing_approved,
    :listing_flagged,
    :listing_expired,
    :listing_revision_approved,
    :listing_revision_rejected,
    :boost_activated,
    :boost_payment_failed,
    :deal_pending_confirmation,
    :deal_reminder,
    :deal_confirmed,
    :deal_auto_closed,
    :deal_rating_requested,
    :deal_unverified,
    :followed_seller_posted,
    :saved_search_match
  ]

  schema "notifications" do
    field :type, Ecto.Enum, values: @types
    field :title, :string
    field :body, :string
    field :data, :map, default: %{}
    field :read_at, :utc_datetime_usec

    belongs_to :user, Flashi.Accounts.User
    belongs_to :actor_user, Flashi.Accounts.User

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end

  @spec changeset(struct(), map()) :: Ecto.Changeset.t()
  def changeset(notification, attrs) do
    notification
    |> cast(attrs, [:user_id, :actor_user_id, :type, :title, :body, :data, :read_at])
    |> validate_required([:user_id, :type, :title, :body])
    |> validate_length(:title, max: 160)
    |> foreign_key_constraint(:user_id)
    |> foreign_key_constraint(:actor_user_id)
  end
end
