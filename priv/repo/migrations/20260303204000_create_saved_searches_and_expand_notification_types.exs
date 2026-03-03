defmodule Flashi.Repo.Migrations.CreateSavedSearchesAndExpandNotificationTypes do
  use Ecto.Migration

  def up do
    create table(:saved_searches, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :query, :string, null: false
      add :city, :string, null: false, default: "moscow"

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:saved_searches, [:user_id, :query, :city])
    create index(:saved_searches, [:city, :inserted_at])

    drop constraint(:notifications, :notifications_type_check)

    create constraint(:notifications, :notifications_type_check,
             check:
               "type IN ('new_interest', 'new_message', 'listing_approved', 'listing_flagged', 'listing_expired', 'listing_revision_approved', 'listing_revision_rejected', 'followed_seller_posted', 'saved_search_match')"
           )
  end

  def down do
    drop constraint(:notifications, :notifications_type_check)

    create constraint(:notifications, :notifications_type_check,
             check:
               "type IN ('new_interest', 'new_message', 'listing_approved', 'listing_flagged', 'listing_expired', 'listing_revision_approved', 'listing_revision_rejected', 'followed_seller_posted')"
           )

    drop_if_exists table(:saved_searches)
  end
end
