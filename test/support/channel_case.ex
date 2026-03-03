defmodule FlashiWeb.ChannelCase do
  @moduledoc false

  use ExUnit.CaseTemplate

  using do
    quote do
      import Phoenix.ChannelTest

      @endpoint FlashiWeb.Endpoint

      import FlashiWeb.ChannelCase
      import Flashi.TestSupport.FixtureFactory
    end
  end

  setup tags do
    Flashi.DataCase.setup_sandbox(tags)
    Flashi.RateLimiter.reset()
    :ok
  end

  def connect_user_socket(user) do
    Phoenix.ChannelTest.__socket__(
      FlashiWeb.UserSocket,
      "user_socket:#{user.id}",
      %{user_id: user.id},
      FlashiWeb.Endpoint,
      test_process: self()
    )
  end

  def anonymous_socket do
    Phoenix.ChannelTest.__socket__(
      FlashiWeb.UserSocket,
      "guest_socket",
      %{},
      FlashiWeb.Endpoint,
      test_process: self()
    )
  end
end
