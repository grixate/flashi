defmodule Flashi.AccountsTest do
  use Flashi.DataCase, async: true

  alias Flashi.Accounts

  test "create and consume email magic link provisions a user once" do
    assert {:ok, raw_token} = Accounts.create_email_login_token("seller@example.com")

    assert {:ok, created_user, :created} = Accounts.consume_email_login_token(raw_token)
    assert created_user.email == "seller@example.com"

    assert {:error, :invalid_or_expired} = Accounts.consume_email_login_token(raw_token)
  end

  test "consuming a new token for the same email reuses the existing user" do
    assert {:ok, first_token} = Accounts.create_email_login_token("buyer@example.com")
    assert {:ok, first_user, :created} = Accounts.consume_email_login_token(first_token)

    assert {:ok, second_token} = Accounts.create_email_login_token("buyer@example.com")
    assert {:ok, second_user, :existing} = Accounts.consume_email_login_token(second_token)

    assert second_user.id == first_user.id
  end

  @tag :edge
  test "invalid email payloads are rejected before a token is created" do
    assert {:error, :invalid_email} = Accounts.create_email_login_token("")
    assert {:error, :invalid_email} = Accounts.create_email_login_token("   ")
    assert {:error, :invalid_email} = Accounts.create_email_login_token("missing-at-symbol")
  end

  @tag :edge
  test "email identity is normalized across whitespace and case" do
    assert {:ok, first_token} = Accounts.create_email_login_token(" Seller@Example.com ")
    assert {:ok, first_user, :created} = Accounts.consume_email_login_token(first_token)

    assert {:ok, second_token} = Accounts.create_email_login_token("seller@example.com")
    assert {:ok, second_user, :existing} = Accounts.consume_email_login_token(second_token)

    assert second_user.id == first_user.id
    assert second_user.email == "seller@example.com"
  end

  test "notification preferences can be toggled by category" do
    assert {:ok, raw_token} = Accounts.create_email_login_token("prefs@example.com")
    assert {:ok, user, :created} = Accounts.consume_email_login_token(raw_token)

    assert Accounts.notification_enabled?(user, "messages")

    assert {:ok, muted_user} = Accounts.update_notification_preference(user, "messages", false)
    refute Accounts.notification_enabled?(muted_user, :messages)

    assert {:ok, restored_user} =
             Accounts.update_notification_preference(muted_user, :messages, true)

    assert Accounts.notification_enabled?(restored_user, "messages")

    assert {:error, :invalid_preference} =
             Accounts.update_notification_preference(user, "unknown", true)
  end
end
