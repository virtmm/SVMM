defmodule Svmm.Agents.VmSnapshots do
  @moduledoc """
  Runtime layer: the snapshots of each VM, as the agent last listed them, in memory only.

  A report lists every snapshot of one VM and replaces the previous one, so a deleted snapshot
  disappears; the agent sends it again after every reconnect (full refresh). Snapshots are never
  persisted: they are read from libvirt, which owns them.
  """
  @table __MODULE__

  @type snapshot :: %{
          name: String.t(),
          parent: String.t(),
          description: String.t(),
          state: String.t(),
          created_at: DateTime.t() | nil,
          current: boolean(),
          kind: String.t(),
          memory: boolean()
        }

  @doc "Stores `%{vm_uuid, snapshots: [snapshot()]}`; an empty list forgets the VM's snapshots."
  @spec put(String.t(), map()) :: :ok
  def put(agent_id, %{vm_uuid: uuid, snapshots: []}) when is_binary(uuid),
    do: delete(agent_id, uuid)

  def put(agent_id, %{vm_uuid: uuid, snapshots: snapshots}) when is_binary(uuid) do
    :ets.insert(@table, {{agent_id, uuid}, snapshots})
    :ok
  end

  def put(_agent_id, _report), do: :ok

  @doc "The snapshots of a VM, oldest first; `[]` when none are known."
  @spec get(String.t(), String.t()) :: [snapshot()]
  def get(agent_id, vm_uuid) do
    case :ets.lookup(@table, {agent_id, vm_uuid}) do
      [{_key, snapshots}] ->
        Enum.sort_by(snapshots, &(&1.created_at || ~U[1970-01-01 00:00:00Z]), DateTime)

      [] ->
        []
    end
  rescue
    ArgumentError -> []
  end

  @spec delete(String.t(), String.t()) :: :ok
  def delete(agent_id, vm_uuid) do
    :ets.delete(@table, {agent_id, vm_uuid})
    :ok
  end

  @doc "Forgets the snapshots of this connection's VMs that are not in `uuids`."
  @spec sync(String.t(), [String.t()]) :: :ok
  def sync(agent_id, uuids) do
    keep = MapSet.new(uuids)

    for {{^agent_id, uuid} = key, _} <- :ets.tab2list(@table),
        not MapSet.member?(keep, uuid),
        do: :ets.delete(@table, key)

    :ok
  end
end
