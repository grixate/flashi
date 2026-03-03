defmodule Flashi.RateLimiterTest do
  use Flashi.DataCase, async: true
  use ExUnitProperties

  alias Flashi.RateLimiter

  @tag :edge
  test "different buckets and identifiers do not interfere" do
    assert :ok = RateLimiter.allow(:magic_link_request, "alpha@example.com", 1, 60)
    assert :ok = RateLimiter.allow(:login_attempt, "alpha@example.com", 1, 60)
    assert :ok = RateLimiter.allow(:magic_link_request, "beta@example.com", 1, 60)
  end

  @tag :edge
  test "returns retry_after of at least one second after crossing the limit" do
    assert :ok = RateLimiter.allow(:login_attempt, "127.0.0.1", 1, 60)

    assert {:error, %{retry_after: retry_after}} =
             RateLimiter.allow(:login_attempt, "127.0.0.1", 1, 60)

    assert retry_after >= 1
  end

  @tag :edge
  test "reset clears stored buckets" do
    assert :ok = RateLimiter.allow(:login_attempt, "127.0.0.1", 1, 60)
    assert {:error, _} = RateLimiter.allow(:login_attempt, "127.0.0.1", 1, 60)

    assert :ok = RateLimiter.reset()
    assert :ok = RateLimiter.allow(:login_attempt, "127.0.0.1", 1, 60)
  end

  @tag :edge
  property "different identifiers in the same bucket stay isolated" do
    check all(
            id1 <- StreamData.string(:alphanumeric, min_length: 1),
            id2 <- StreamData.string(:alphanumeric, min_length: 1),
            id1 != id2
          ) do
      RateLimiter.reset()

      assert :ok = RateLimiter.allow(:search, id1, 1, 60)
      assert :ok = RateLimiter.allow(:search, id2, 1, 60)
      assert {:error, _} = RateLimiter.allow(:search, id1, 1, 60)
    end
  end
end
