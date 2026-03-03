defmodule Flashi.Repo.Migrations.CreateDeals do
  use Ecto.Migration

  def change do
    create table(:deals, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :listing_id, :binary_id, null: false

      add :conversation_id,
          references(:conversations, type: :binary_id, on_delete: :delete_all),
          null: false

      add :seller_id,
          references(:users, type: :binary_id, on_delete: :delete_all),
          null: false

      add :buyer_id,
          references(:users, type: :binary_id, on_delete: :delete_all),
          null: false

      add :status, :string, null: false, default: "pending_buyer_confirmation"
      add :seller_marked_sold_at, :utc_datetime_usec
      add :buyer_confirmed_at, :utc_datetime_usec
      add :confirmed_at, :utc_datetime_usec

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:deals, [:conversation_id])
    create unique_index(:deals, [:listing_id])
    create index(:deals, [:seller_id, :inserted_at])
    create index(:deals, [:buyer_id, :inserted_at])

    create constraint(:deals, :deals_status_check,
             check: "status IN ('pending_buyer_confirmation', 'confirmed', 'unverified')"
           )
  end
end
