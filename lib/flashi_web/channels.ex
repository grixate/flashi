defmodule FlashiWeb.FeedChannel do
  use FlashiWeb, :channel

  @impl true
  def join("feed:" <> city, _payload, socket) do
    {:ok, %{city: city, status: "connected"}, assign(socket, :city, city)}
  end
end

defmodule FlashiWeb.ListingChannel do
  use FlashiWeb, :channel

  @impl true
  def join("listing:" <> listing_id, _payload, socket) do
    {:ok, %{listing_id: listing_id, status: "connected"}, assign(socket, :listing_id, listing_id)}
  end
end

defmodule FlashiWeb.ConversationChannel do
  use FlashiWeb, :channel

  @impl true
  def join("conversation:" <> conversation_id, _payload, socket) do
    {:ok, %{conversation_id: conversation_id, status: "connected"},
     assign(socket, :conversation_id, conversation_id)}
  end

  @impl true
  def handle_in("new_message", payload, socket) do
    broadcast!(socket, "new_message", payload)
    {:reply, :ok, socket}
  end

  def handle_in("typing", payload, socket) do
    broadcast!(socket, "user_typing", payload)
    {:reply, :ok, socket}
  end

  def handle_in("mark_read", payload, socket) do
    broadcast!(socket, "message_read", payload)
    {:reply, :ok, socket}
  end
end

defmodule FlashiWeb.UserChannel do
  use FlashiWeb, :channel

  @impl true
  def join("user:" <> user_id, _payload, socket) do
    {:ok, %{user_id: user_id, status: "connected"}, assign(socket, :user_id, user_id)}
  end
end
