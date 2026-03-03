defmodule Flashi.Repo.Migrations.CreateConversationsAndMessages do
  use Ecto.Migration

  def change do
    create table(:conversations, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :listing_id, :binary_id, null: false

      add :buyer_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :seller_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :status, :string, null: false, default: "open"
      add :last_message_preview, :string, size: 280
      add :last_message_at, :utc_datetime_usec
      add :buyer_last_read_at, :utc_datetime_usec
      add :seller_last_read_at, :utc_datetime_usec

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:conversations, [:listing_id, :buyer_id])
    create index(:conversations, [:buyer_id, :updated_at])
    create index(:conversations, [:seller_id, :updated_at])

    create constraint(:conversations, :conversations_status_check,
             check: "status IN ('open', 'closed')"
           )

    create table(:messages, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :conversation_id, references(:conversations, type: :binary_id, on_delete: :delete_all),
        null: false

      add :sender_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :body, :text, null: false
      add :read_at, :utc_datetime_usec

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:messages, [:conversation_id, :inserted_at])
    create index(:messages, [:sender_id, :inserted_at])
  end
end
