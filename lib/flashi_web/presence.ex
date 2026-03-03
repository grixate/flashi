defmodule FlashiWeb.Presence do
  @moduledoc false

  use Phoenix.Presence,
    otp_app: :flashi,
    pubsub_server: Flashi.PubSub
end
