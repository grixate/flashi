defmodule FlashiWeb.ChannelsTest do
  use FlashiWeb.ChannelCase, async: true

  alias FlashiWeb.{ConversationChannel, FeedChannel, ListingChannel, UserChannel}

  @tag :channel
  test "public channels reject malformed empty topics" do
    assert {:error, %{reason: "invalid_topic"}} =
             subscribe_and_join(anonymous_socket(), FeedChannel, "feed:")

    assert {:error, %{reason: "invalid_topic"}} =
             subscribe_and_join(anonymous_socket(), ListingChannel, "listing:")
  end

  @tag :channel
  test "conversation channel rejects guests and non-participants" do
    seller = user_fixture()
    buyer = user_fixture(%{email: "buyer@example.com"})
    intruder = user_fixture(%{email: "intruder@example.com"})
    listing = active_listing_fixture(seller)
    conversation = conversation_fixture(listing, buyer)

    assert {:error, %{reason: "unauthorized"}} =
             subscribe_and_join(
               anonymous_socket(),
               ConversationChannel,
               "conversation:#{conversation.id}"
             )

    assert {:error, %{reason: "unauthorized"}} =
             subscribe_and_join(
               connect_user_socket(intruder),
               ConversationChannel,
               "conversation:#{conversation.id}"
             )
  end

  @tag :channel
  test "conversation channel accepts participants and rejects malformed payloads" do
    seller = user_fixture()
    buyer = user_fixture(%{email: "buyer-two@example.com"})
    listing = active_listing_fixture(seller)
    conversation = conversation_fixture(listing, buyer)

    {:ok, _, socket} =
      subscribe_and_join(
        connect_user_socket(buyer),
        ConversationChannel,
        "conversation:#{conversation.id}"
      )

    ref = push(socket, "new_message", %{body: "Привет"})
    assert_reply ref, :ok
    assert_broadcast "new_message", %{"body" => "Привет"}

    bad_ref = push(socket, "new_message", "bad")
    assert_reply bad_ref, :error, %{reason: "invalid_payload"}

    typing_ref = push(socket, "typing", %{typing: false})
    assert_reply typing_ref, :ok
    assert_broadcast "user_typing", %{"typing" => false}

    mark_read_ref = push(socket, "mark_read", %{message_id: Ecto.UUID.generate()})
    assert_reply mark_read_ref, :ok
    assert_broadcast "message_read", payload
    assert is_binary(payload["message_id"] || payload[:message_id])
  end

  @tag :channel
  test "user channel only allows the matching authenticated user" do
    user = user_fixture()
    other_user = user_fixture(%{email: "other-user@example.com"})
    user_id = user.id

    assert {:ok, %{user_id: ^user_id}, _socket} =
             subscribe_and_join(connect_user_socket(user), UserChannel, "user:#{user_id}")

    assert {:error, %{reason: "unauthorized"}} =
             subscribe_and_join(connect_user_socket(other_user), UserChannel, "user:#{user_id}")
  end
end
