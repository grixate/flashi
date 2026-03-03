defmodule Flashi.Repo.Migrations.AddBuyerRatingToDeals do
  use Ecto.Migration

  def change do
    alter table(:deals) do
      add :buyer_rating, :integer
      add :buyer_review, :text
      add :buyer_rated_at, :utc_datetime_usec
    end

    create constraint(:deals, :deals_buyer_rating_check,
             check: "buyer_rating IS NULL OR buyer_rating BETWEEN 1 AND 5"
           )
  end
end
