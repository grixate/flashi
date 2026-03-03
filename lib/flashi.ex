defmodule Flashi do
  @moduledoc """
  Flashi keeps the contexts that define the marketplace domain
  and the supporting application services.
  """

  @spec version() :: String.t()
  def version do
    Application.spec(:flashi, :vsn)
    |> to_string()
  end

  @spec health_payload() :: map()
  def health_payload do
    %{
      app: "flashi",
      status: "ok",
      version: version()
    }
  end
end
