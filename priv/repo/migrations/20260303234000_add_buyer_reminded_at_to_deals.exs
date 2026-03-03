defmodule Flashi.Repo.Migrations.AddBuyerRemindedAtToDeals do
  use Ecto.Migration

  def change do
    alter table(:deals) do
      add :buyer_reminded_at, :utc_datetime_usec
    end
  end
end
