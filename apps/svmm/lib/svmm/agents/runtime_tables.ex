defmodule Svmm.Agents.VmTables do
  @moduledoc """
  Owns the in-memory tables of the runtime layer's per-VM data: `Svmm.Agents.VmStates`
  (power state) and `Svmm.Agents.VmUsage` (CPU and memory use).

  Those two modules are plain functions over public ETS tables, so reads never go
  through a process. A table dies with its owner, which is why one small process owns
  both; it does nothing else.
  """
  use GenServer

  @tables [Svmm.Agents.VmStates, Svmm.Agents.VmUsage]

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    for table <- @tables,
        do: :ets.new(table, [:named_table, :public, :set, read_concurrency: true])

    {:ok, nil}
  end
end
