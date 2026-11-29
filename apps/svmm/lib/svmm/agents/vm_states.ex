defmodule Svmm.Agents.VmStates do
  @moduledoc """
  Runtime layer: the last reported power state of each VM, in memory only.

  Power states change constantly and are re-reported by the agents after a
  restart, so they are deliberately not persisted (the persistent definition of
  a VM lives in `Svmm.Topology`). Until an agent reports again, a VM has no state
  here and reads as `:unknown`.

  Backed by a public ETS table owned by this process, so reads never block.
  """
  use GenServer

  @table __MODULE__

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @spec put(String.t(), String.t(), atom()) :: :ok
  def put(agent_id, vm_uuid, state) do
    :ets.insert(@table, {{agent_id, vm_uuid}, state})
    :ok
  end

  @spec get(String.t(), String.t()) :: atom()
  def get(agent_id, vm_uuid) do
    case :ets.lookup(@table, {agent_id, vm_uuid}) do
      [{_key, state}] -> state
      [] -> :unknown
    end
  rescue
    ArgumentError -> :unknown
  end

  @spec delete(String.t(), String.t()) :: :ok
  def delete(agent_id, vm_uuid) do
    :ets.delete(@table, {agent_id, vm_uuid})
    :ok
  end

  @doc "Forgets the states of this connection's VMs that are not in `uuids`."
  @spec sync(String.t(), [String.t()]) :: :ok
  def sync(agent_id, uuids) do
    keep = MapSet.new(uuids)

    for {{^agent_id, uuid} = key, _state} <- :ets.tab2list(@table),
        not MapSet.member?(keep, uuid) do
      :ets.delete(@table, key)
    end

    :ok
  end

  @impl true
  def init(_opts) do
    :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    {:ok, nil}
  end
end
