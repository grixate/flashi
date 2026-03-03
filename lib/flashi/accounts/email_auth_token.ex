defmodule Flashi.Accounts.EmailAuthToken do
  @moduledoc """
  Single-use magic link tokens for email authentication.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "email_auth_tokens" do
    field :email, :string
    field :token_hash, :string
    field :expires_at, :utc_datetime_usec
    field :used_at, :utc_datetime_usec

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end

  @spec changeset(struct(), map()) :: Ecto.Changeset.t()
  def changeset(token, attrs) do
    token
    |> cast(attrs, [:email, :token_hash, :expires_at, :used_at])
    |> validate_required([:email, :token_hash, :expires_at])
    |> unique_constraint(:token_hash)
  end
end
