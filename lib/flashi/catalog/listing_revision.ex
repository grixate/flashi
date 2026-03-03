defmodule Flashi.Catalog.ListingRevision do
  @moduledoc """
  Pending moderated edits for already-approved listings.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "listing_revisions" do
    field :listing_id, :binary_id
    field :title, :string
    field :description, :string

    field :status, Ecto.Enum,
      values: [:pending_moderation, :approved, :rejected],
      default: :pending_moderation

    field :moderation_result, :map

    timestamps(type: :utc_datetime_usec)
  end

  @spec changeset(struct(), map()) :: Ecto.Changeset.t()
  def changeset(revision, attrs) do
    revision
    |> cast(attrs, [:listing_id, :title, :description, :status, :moderation_result])
    |> validate_required([:listing_id, :title, :description])
    |> validate_length(:title, max: 250)
    |> validate_length(:description, max: 2_500)
  end
end
