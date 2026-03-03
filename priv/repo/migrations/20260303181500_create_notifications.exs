defmodule Flashi.Repo.Migrations.CreateNotifications do
  use Ecto.Migration

  def change do
    create table(:notifications, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :actor_user_id, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :type, :string, null: false
      add :title, :string, null: false
      add :body, :text, null: false
      add :data, :map, null: false, default: %{}
      add :read_at, :utc_datetime_usec

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:notifications, [:user_id, :inserted_at])
    create index(:notifications, [:user_id, :read_at, :inserted_at])

    create constraint(:notifications, :notifications_type_check,
             check:
               "type IN ('new_interest', 'new_message', 'listing_approved', 'listing_flagged', 'listing_expired')"
           )
  end
end
