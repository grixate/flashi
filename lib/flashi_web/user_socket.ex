defmodule FlashiWeb.UserSocket do
  use Phoenix.Socket

  channel "feed:*", FlashiWeb.FeedChannel
  channel "listing:*", FlashiWeb.ListingChannel
  channel "conversation:*", FlashiWeb.ConversationChannel
  channel "user:*", FlashiWeb.UserChannel

  @impl true
  def connect(%{"user_id" => user_id}, socket, _connect_info) when is_binary(user_id) do
    {:ok, assign(socket, :user_id, user_id)}
  end

  def connect(_params, socket, _connect_info), do: {:ok, socket}

  @impl true
  def id(%{assigns: %{user_id: user_id}}), do: "user_socket:#{user_id}"
  def id(_socket), do: nil
end
