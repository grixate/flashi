defmodule Flashi.Types.MediaList do
  @moduledoc """
  Stores the listing media collection as a JSON value while preserving
  the spec's array-of-maps shape.
  """

  @behaviour Ecto.Type

  @impl true
  def type, do: :map

  @impl true
  def cast(value) when is_list(value), do: {:ok, value}
  def cast(value) when is_map(value), do: {:ok, [value]}
  def cast(_value), do: :error

  @impl true
  def load(value) when is_list(value), do: {:ok, value}
  def load(nil), do: {:ok, []}
  def load(_value), do: :error

  @impl true
  def dump(value) when is_list(value), do: {:ok, value}
  def dump(value) when is_map(value), do: {:ok, [value]}
  def dump(_value), do: :error

  @impl true
  def embed_as(_format), do: :self

  @impl true
  def equal?(left, right), do: left == right
end
