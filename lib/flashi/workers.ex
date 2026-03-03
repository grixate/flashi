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
