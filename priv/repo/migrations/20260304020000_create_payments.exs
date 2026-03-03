defmodule Flashi.Repo.Migrations.CreatePayments do
  use Ecto.Migration

  def change do
    create table(:payments, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :listing_id, :binary_id, null: false

      add :kind, :string, null: false
      add :status, :string, null: false, default: "pending"
      add :provider, :string, null: false, default: "yookassa"
      add :provider_payment_id, :string, null: false
      add :amount, :integer, null: false
      add :currency, :string, null: false, default: "RUB"
      add :checkout_url, :string
      add :raw_payload, :map
      add :confirmed_at, :utc_datetime_usec

      timestamps(type: :utc_datetime_usec)
    end

    create index(:payments, [:listing_id, :inserted_at])
    create index(:payments, [:user_id, :inserted_at])
    create unique_index(:payments, [:provider_payment_id])

    create constraint(:payments, :payments_kind_check,
             check: "kind IN ('boost_6h', 'boost_lifetime')"
           )

    create constraint(:payments, :payments_status_check,
             check: "status IN ('pending', 'succeeded', 'failed', 'canceled')"
           )

    create constraint(:payments, :payments_amount_check, check: "amount > 0")
  end
end
