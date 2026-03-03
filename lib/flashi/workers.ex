defmodule Flashi.Workers.ModerateListing do
  @moduledoc false

  use Oban.Worker, queue: :default, max_attempts: 5

  alias Flashi.Catalog

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"listing_id" => listing_id}}) do
    case Catalog.get_listing(listing_id) do
      nil ->
        :ok

      listing ->
        case Catalog.moderate_listing(listing) do
          {:ok, _updated_listing} -> :ok
          {:error, _changeset} -> {:error, :moderation_failed}
        end
    end
  end
end

defmodule Flashi.Workers.RemindPendingDeal do
  @moduledoc false

  use Oban.Worker, queue: :notifications, max_attempts: 5

  alias Flashi.Trust

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"deal_id" => deal_id}}) do
    case Trust.get_deal(deal_id) do
      nil ->
        :ok

      %{status: :pending_buyer_confirmation, buyer_reminded_at: nil, seller: seller} = deal
      when not is_nil(seller) ->
        case Trust.send_buyer_reminder(deal, deal.seller) do
          {:ok, _updated_deal} -> :ok
          {:error, :cooldown} -> :ok
          {:error, :invalid_state} -> :ok
          {:error, :forbidden} -> :ok
        end

      _deal ->
        :ok
    end
  end
end

defmodule Flashi.Workers.PromptDealRating do
  @moduledoc false

  use Oban.Worker, queue: :notifications, max_attempts: 5

  alias Flashi.{Notifications, Trust}

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"deal_id" => deal_id}}) do
    case Trust.get_deal(deal_id) do
      nil ->
        :ok

      %{status: status, buyer_rating: nil} = deal when status in [:confirmed, :unverified] ->
        case Notifications.notify_deal_rating_requested(deal) do
          {:ok, :disabled} -> :ok
          {:ok, _notification} -> :ok
          {:error, _changeset} -> {:error, :rating_prompt_failed}
        end

      _deal ->
        :ok
    end
  end
end

defmodule Flashi.Workers.CloseStalePendingDeal do
  @moduledoc false

  use Oban.Worker, queue: :notifications, max_attempts: 5

  alias Flashi.Trust

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"deal_id" => deal_id}}) do
    case Trust.get_deal(deal_id) do
      nil ->
        :ok

      %{status: :pending_buyer_confirmation, seller: seller} = deal when not is_nil(seller) ->
        case Trust.finalize_unverified(deal, seller, source: :system_timeout) do
          {:ok, _updated_deal} -> :ok
          {:error, :invalid_state} -> :ok
          {:error, :forbidden} -> :ok
        end

      _deal ->
        :ok
    end
  end
end

defmodule Flashi.Workers.ExpireListing do
  @moduledoc false

  use Oban.Worker, queue: :default, max_attempts: 5

  alias Flashi.Catalog

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"listing_id" => listing_id}}) do
    case Catalog.get_listing(listing_id) do
      nil ->
        :ok

      listing ->
        case Catalog.expire_listing(listing) do
          {:ok, _updated_listing} -> :ok
          {:error, _changeset} -> {:error, :expiration_failed}
        end
    end
  end
end

defmodule Flashi.Workers.ModerateListingRevision do
  @moduledoc false

  use Oban.Worker, queue: :default, max_attempts: 5

  alias Flashi.Catalog

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"listing_revision_id" => listing_revision_id}}) do
    case Catalog.get_listing_revision(listing_revision_id) do
      nil ->
        :ok

      revision ->
        case Catalog.moderate_listing_revision(revision) do
          {:ok, _updated_revision} -> :ok
          {:error, :listing_missing} -> {:error, :listing_missing}
          {:error, _changeset} -> {:error, :revision_moderation_failed}
        end
    end
  end
end
