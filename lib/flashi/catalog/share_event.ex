defmodule Flashi.Catalog.ShareEvent do
  @moduledoc """
  Share event analytics for listings.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @targets [:vk_wall, :vk_story, :telegram, :whatsapp, :system, :copy_link]

  schema "share_events" do
    field :listing_id, :binary_id
    field :target, Ecto.Enum, values: @targets

    belongs_to :user, Flashi.Accounts.User

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end

  @spec changeset(struct(), map()) :: Ecto.Changeset.t()
  def changeset(share_event, attrs) do
    share_event
    |> cast(attrs, [:listing_id, :user_id, :target])
    |> validate_required([:listing_id, :target])
  end
end
