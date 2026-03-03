defmodule Flashi.Catalog.Category do
  @moduledoc """
  Category taxonomy for marketplace listings.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "categories" do
    field :name, :string
    field :slug, :string
    field :icon, :string
    field :sort_order, :integer

    belongs_to :parent, __MODULE__

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end

  @spec changeset(struct(), map()) :: Ecto.Changeset.t()
  def changeset(category, attrs) do
    category
    |> cast(attrs, [:name, :slug, :icon, :sort_order, :parent_id])
    |> validate_required([:name, :slug, :sort_order])
    |> unique_constraint(:slug)
  end
end
