defmodule FlashiWeb.UserSocket do
  use Phoenix.Socket

  channel "feed:*", FlashiWeb.FeedChannel
  channel "listing:*", FlashiWeb.ListingChannel
  channel "conversation:*", FlashiWeb.ConversationChannel
  channel "user:*", FlashiWeb.UserChannel

  @impl true
  def connect(_params, socket, _connect_info), do: {:ok, socket}

  @impl true
  def id(_socket), do: nil
end
