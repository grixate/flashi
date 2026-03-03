defmodule Flashi.WorkersTest do
  use Flashi.DataCase, async: true

  import Flashi.TestSupport.FixtureFactory

  alias Flashi.Billing
  alias Flashi.Catalog
  alias Flashi.Workers

  @tag :worker
  test "workers return :ok when the target record is missing" do
    missing_id = Ecto.UUID.generate()

    assert :ok = Workers.ModerateListing.perform(%Oban.Job{args: %{"listing_id" => missing_id}})

    assert :ok =
             Workers.ModerateListingRevision.perform(%Oban.Job{
               args: %{"listing_revision_id" => missing_id}
             })

    assert :ok = Workers.ExpireListing.perform(%Oban.Job{args: %{"listing_id" => missing_id}})
    assert :ok = Workers.RemindPendingDeal.perform(%Oban.Job{args: %{"deal_id" => missing_id}})
    assert :ok = Workers.PromptDealRating.perform(%Oban.Job{args: %{"deal_id" => missing_id}})

    assert :ok =
             Workers.CloseStalePendingDeal.perform(%Oban.Job{args: %{"deal_id" => missing_id}})
  end

  @tag :worker
  test "expire listing worker is idempotent for already expired records and clears boost state" do
    seller = user_fixture()
    listing = expired_listing_fixture(seller, %{boosted: true, boosted_until: DateTime.utc_now()})

    assert :ok = Workers.ExpireListing.perform(%Oban.Job{args: %{"listing_id" => listing.id}})

    refreshed = Catalog.get_listing!(listing.id)

    assert refreshed.status == :expired
    refute refreshed.boosted
    assert is_nil(refreshed.boosted_until)
  end

  @tag :worker
  test "prompt rating worker is a no-op when the deal is already rated" do
    seller = user_fixture(%{email: "rated-seller@example.com"})
    buyer = user_fixture(%{email: "rated-buyer@example.com"})
    listing = active_listing_fixture(seller)
    deal = confirmed_deal_fixture(listing, seller, buyer)

    assert {:ok, rated_deal} =
             Flashi.Trust.rate_seller(deal, buyer, %{
               "buyer_rating" => "5",
               "buyer_review" => "Все хорошо"
             })

    assert :ok = Workers.PromptDealRating.perform(%Oban.Job{args: %{"deal_id" => rated_deal.id}})
  end

  @tag :worker
  test "reminder worker respects cooldown after the first reminder" do
    seller = user_fixture(%{email: "worker-reminder-seller@example.com"})
    buyer = user_fixture(%{email: "worker-reminder-buyer@example.com"})
    listing = active_listing_fixture(seller)
    deal = pending_deal_fixture(listing, seller, buyer)

    assert :ok = Workers.RemindPendingDeal.perform(%Oban.Job{args: %{"deal_id" => deal.id}})
    reminded = Flashi.Trust.get_deal(deal.id)
    assert %DateTime{} = reminded.buyer_reminded_at

    assert :ok = Workers.RemindPendingDeal.perform(%Oban.Job{args: %{"deal_id" => deal.id}})
    assert Flashi.Trust.get_deal(deal.id).buyer_reminded_at == reminded.buyer_reminded_at
  end

  @tag :worker
  test "late failed payment webhook does not downgrade an already successful payment" do
    seller = user_fixture(%{email: "worker-payment-seller@example.com"})
    listing = active_listing_fixture(seller)
    payment = payment_fixture(listing, seller, %{tier: "boost_6h"})

    assert {:ok, _} =
             Billing.process_yookassa_webhook(
               payment.provider_payment_id,
               "succeeded",
               %{"status" => "succeeded"}
             )

    assert {:ok, payment_after_failed} =
             Billing.process_yookassa_webhook(
               payment.provider_payment_id,
               "failed",
               %{"status" => "failed"}
             )

    assert payment_after_failed.status == :succeeded
  end
end
