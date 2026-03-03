defmodule Flashi.RateLimiter do
  @moduledoc """
  Simple ETS-backed sliding window rate limiter.
  """

  use GenServer

  @table :flashi_rate_limits

  def start_link(_opts) do
    GenServer.start_link(__MODULE__, %{}, name: __MODULE__)
  end

  @spec allow(term(), term(), pos_integer(), pos_integer()) ::
          :ok | {:error, %{retry_after: non_neg_integer()}}
  def allow(bucket, identifier, limit, window_seconds) do
    GenServer.call(__MODULE__, {:allow, {bucket, identifier}, limit, window_seconds})
  end

  @spec reset() :: :ok
  def reset do
    case :ets.whereis(@table) do
      :undefined ->
        :ok

      tid ->
        :ets.delete_all_objects(tid)
        :ok
    end
  end

  @impl true
  def init(state) do
    if :ets.whereis(@table) == :undefined do
      :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    end

    {:ok, state}
  end

  @impl true
  def handle_call({:allow, key, limit, window_seconds}, _from, state) do
    now = System.system_time(:second)
    timestamps = lookup(key)
    recent_timestamps = Enum.filter(timestamps, &(&1 > now - window_seconds))

    reply =
      if length(recent_timestamps) >= limit do
        oldest = Enum.min(recent_timestamps)
        {:error, %{retry_after: max(window_seconds - (now - oldest), 1)}}
      else
        :ets.insert(@table, {key, [now | recent_timestamps]})
        :ok
      end

    {:reply, reply, state}
  end

  defp lookup(key) do
    case :ets.lookup(@table, key) do
      [{^key, timestamps}] -> timestamps
      [] -> []
    end
  end
end
