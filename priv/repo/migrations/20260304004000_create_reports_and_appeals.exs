defmodule Flashi.Repo.Migrations.CreateReportsAndAppeals do
  use Ecto.Migration

  def change do
    create table(:reports, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :listing_id, :binary_id, null: false

      add :reporter_user_id, references(:users, type: :binary_id, on_delete: :delete_all),
        null: false

      add :target_user_id, references(:users, type: :binary_id, on_delete: :nilify_all),
        null: false

      add :reason, :string, null: false
      add :details, :text
      add :status, :string, null: false, default: "open"

      add :resolved_by_admin_id, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :resolved_at, :utc_datetime_usec

      timestamps(type: :utc_datetime_usec)
    end

    create index(:reports, [:status])
    create index(:reports, [:listing_id])
    create index(:reports, [:reporter_user_id])

    create table(:appeals, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :listing_id, :binary_id, null: false
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :reason, :text, null: false
      add :status, :string, null: false, default: "open"

      add :resolved_by_admin_id, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :resolved_at, :utc_datetime_usec

      timestamps(type: :utc_datetime_usec)
    end

    create index(:appeals, [:status])
    create index(:appeals, [:listing_id])
    create index(:appeals, [:user_id])
  end
end
