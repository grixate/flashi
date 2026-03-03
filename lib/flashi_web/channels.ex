defmodule FlashiWeb.FeedChannel do
  use FlashiWeb, :channel

  @impl true
  def join("feed:", _payload, _socket), do: {:error, %{reason: "invalid_topic"}}

  def join("feed:" <> city, _payload, socket) do
    {:ok, %{city: city, status: "connected"}, assign(socket, :city, city)}
  end
end

defmodule FlashiWeb.ListingChannel do
  use FlashiWeb, :channel

  @impl true
  def join("listing:", _payload, _socket), do: {:error, %{reason: "invalid_topic"}}

  def join("listing:" <> listing_id, _payload, socket) do
    {:ok, %{listing_id: listing_id, status: "connected"}, assign(socket, :listing_id, listing_id)}
  end
end

defmodule FlashiWeb.ConversationChannel do
  use FlashiWeb, :channel

  alias Flashi.{Accounts, Messaging}

  @impl true
  def join("conversation:", _payload, _socket), do: {:error, %{reason: "invalid_topic"}}

  def join("conversation:" <> conversation_id, _payload, socket) do
    with {:ok, user} <- current_user(socket),
         %{} <- Messaging.get_conversation_for_user(conversation_id, user) do
      {:ok, %{conversation_id: conversation_id, status: "connected"},
       assign(socket, :conversation_id, conversation_id)}
    else
      nil -> {:error, %{reason: "unauthorized"}}
      {:error, reason} -> {:error, %{reason: reason}}
    end
  end

  @impl true
  def handle_in("new_message", payload, socket) do
    if is_map(payload) and is_binary(map_value(payload, "body")) do
      broadcast!(socket, "new_message", payload)
      {:reply, :ok, socket}
    else
      {:reply, {:error, %{reason: "invalid_payload"}}, socket}
    end
  end

  def handle_in("typing", payload, socket) do
    if is_map(payload) and is_boolean(map_value(payload, "typing")) do
      broadcast!(socket, "user_typing", payload)
      {:reply, :ok, socket}
    else
      {:reply, {:error, %{reason: "invalid_payload"}}, socket}
    end
  end

  def handle_in("mark_read", payload, socket) do
    if is_map(payload) and is_binary(map_value(payload, "message_id")) do
      broadcast!(socket, "message_read", payload)
      {:reply, :ok, socket}
    else
      {:reply, {:error, %{reason: "invalid_payload"}}, socket}
    end
  end

  defp current_user(%{assigns: %{user_id: user_id}}) when is_binary(user_id) do
    case Accounts.get_user(user_id) do
      nil -> {:error, "unauthorized"}
      user -> {:ok, user}
    end
  end

  defp current_user(_socket), do: {:error, "unauthorized"}

  defp map_value(map, key) do
    case Map.fetch(map, key) do
      {:ok, value} ->
        value

      :error ->
        atom_key = String.to_existing_atom(key)
        Map.get(map, atom_key)
    end
  rescue
    ArgumentError -> Map.get(map, key)
  end
end

defmodule FlashiWeb.UserChannel do
  use FlashiWeb, :channel

  @impl true
  def join("user:", _payload, _socket), do: {:error, %{reason: "invalid_topic"}}

  def join("user:" <> user_id, _payload, socket) do
    if socket.assigns[:user_id] == user_id do
      {:ok, %{user_id: user_id, status: "connected"}, assign(socket, :user_id, user_id)}
    else
      {:error, %{reason: "unauthorized"}}
    end
  end
end
