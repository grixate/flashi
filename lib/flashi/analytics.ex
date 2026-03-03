defmodule Flashi.Analytics do
  @moduledoc """
  Analytics event catalog and aggregation boundaries.
  """

  alias Flashi.Analytics.Event

  @event_types [
    "listing_created",
    "listing_approved",
    "listing_viewed",
    "listing_expired",
    "listing_reposted",
    "feed_swipe",
    "search_performed",
    "flash_interest",
    "message_sent",
    "deal_completed",
    "boost_purchased",
    "share_clicked",
    "search_saved"
  ]

  @spec event_types() :: list(String.t())
  def event_types, do: @event_types

  @spec schema_module() :: module()
  def schema_module, do: Event
end
