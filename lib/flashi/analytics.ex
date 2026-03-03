defmodule Flashi.Analytics do
  @moduledoc """
  Analytics event catalog and aggregation boundaries.
  """

  import Ecto.Query, warn: false

  alias Flashi.Accounts.User
  alias Flashi.Analytics.Event
  alias Flashi.Repo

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
    "search_saved",
    "admin_listing_approved",
    "admin_listing_flagged",
    "admin_listing_removed",
    "admin_user_banned",
    "admin_report_resolved",
    "admin_report_dismissed",
    "admin_appeal_approved",
    "admin_appeal_rejected"
  ]

  @spec event_types() :: list(String.t())
  def event_types, do: @event_types

  @spec schema_module() :: module()
  def schema_module, do: Event

  @spec track_event(User.t() | nil, String.t(), map()) ::
          {:ok, Event.t()} | {:error, Ecto.Changeset.t()}
  def track_event(user, event_type, properties \\ %{})
      when is_binary(event_type) and is_map(properties) do
    %Event{}
    |> Event.changeset(%{
      user_id: if(user, do: user.id, else: nil),
      event_type: event_type,
      properties: properties
    })
    |> Repo.insert()
  end

  @spec list_admin_audit_events(pos_integer()) :: [Event.t()]
  def list_admin_audit_events(limit \\ 12) do
    Event
    |> where([event], like(event.event_type, "admin_%"))
    |> order_by([event], desc: event.inserted_at)
    |> limit(^limit)
    |> preload([:user])
    |> Repo.all()
  end
end
