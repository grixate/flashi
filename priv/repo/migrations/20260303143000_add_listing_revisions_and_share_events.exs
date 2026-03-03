defmodule Flashi.Repo.Migrations.AddListingRevisionsAndShareEvents do
  use Ecto.Migration

  def change do
    create table(:listing_revisions, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :listing_id, :binary_id, null: false
      add :title, :string, size: 250, null: false
      add :description, :text, null: false
      add :status, :string, null: false, default: "pending_moderation"
      add :moderation_result, :map

      timestamps(type: :utc_datetime_usec)
    end

    create index(:listing_revisions, [:listing_id, :status])

    create constraint(:listing_revisions, :listing_revisions_status_check,
             check: "status IN ('pending_moderation', 'approved', 'rejected')"
           )

    create table(:share_events, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :listing_id, :binary_id, null: false
      add :user_id, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :target, :string, null: false

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:share_events, [:listing_id, :inserted_at])
    create index(:share_events, [:user_id, :inserted_at])

    create constraint(:share_events, :share_events_target_check,
             check:
               "target IN ('vk_wall', 'vk_story', 'telegram', 'whatsapp', 'system', 'copy_link')"
           )
  end
end
