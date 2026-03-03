defmodule Flashi.Repo.Migrations.CreateFollowsAndExpandNotificationTypes do
  use Ecto.Migration

  def up do
    create table(:follows, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :follower_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :seller_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:follows, [:follower_id, :seller_id])
    create index(:follows, [:seller_id, :inserted_at])
    create index(:follows, [:follower_id, :inserted_at])

    create constraint(:follows, :follows_no_self_follow_check, check: "follower_id <> seller_id")

    drop constraint(:notifications, :notifications_type_check)

    create constraint(:notifications, :notifications_type_check,
             check:
               "type IN ('new_interest', 'new_message', 'listing_approved', 'listing_flagged', 'listing_expired', 'listing_revision_approved', 'listing_revision_rejected', 'followed_seller_posted')"
           )
  end

  def down do
    drop constraint(:notifications, :notifications_type_check)

    create constraint(:notifications, :notifications_type_check,
             check:
               "type IN ('new_interest', 'new_message', 'listing_approved', 'listing_flagged', 'listing_expired', 'listing_revision_approved', 'listing_revision_rejected')"
           )

    drop_if_exists table(:follows)
  end
end
