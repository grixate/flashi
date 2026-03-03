defmodule Flashi.Repo.Migrations.ExpandNotificationTypesForBoostPayments do
  use Ecto.Migration

  def up do
    drop constraint(:notifications, :notifications_type_check)

    create constraint(:notifications, :notifications_type_check,
             check:
               "type IN ('new_interest', 'new_message', 'listing_approved', 'listing_flagged', 'listing_expired', 'listing_revision_approved', 'listing_revision_rejected', 'boost_activated', 'boost_payment_failed', 'deal_pending_confirmation', 'deal_reminder', 'deal_confirmed', 'deal_auto_closed', 'deal_rating_requested', 'deal_unverified', 'followed_seller_posted', 'saved_search_match')"
           )
  end

  def down do
    drop constraint(:notifications, :notifications_type_check)

    create constraint(:notifications, :notifications_type_check,
             check:
               "type IN ('new_interest', 'new_message', 'listing_approved', 'listing_flagged', 'listing_expired', 'listing_revision_approved', 'listing_revision_rejected', 'deal_pending_confirmation', 'deal_reminder', 'deal_confirmed', 'deal_auto_closed', 'deal_rating_requested', 'deal_unverified', 'followed_seller_posted', 'saved_search_match')"
           )
  end
end
