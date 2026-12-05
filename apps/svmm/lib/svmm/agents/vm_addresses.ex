defmodule Svmm.Agents.VmAddresses do
  @moduledoc """
  Runtime layer: the IP addresses of the running VMs, as the agent discovers them (guest
  agent, DHCP lease, ARP table), in memory only.

  Each report replaces the previous one of its agent, so a VM that stopped, or that has no
  address any more, disappears. An entry nobody refreshed for `stale_after/0` seconds reads
  as absent, so the UI never shows addresses of a VM whose agent went away. Addresses are
  never persisted: they are meaningless after a restart.
  """
  @table __MODULE__
  @stale_after 120

  @type address :: %{
          ip: String.t(),
          prefix: non_neg_integer(),
          family: String.t(),
          source: String.t()
        }
  @type interface :: %{name: String.t(), mac: String.t(), addresses: [address()]}

  @doc "Seconds after which an entry that was not refreshed is ignored."
  @spec stale_after() :: pos_integer()
  def stale_after, do: @stale_after

  @doc """
  Stores one agent's report, `%{vms: [%{vm_uuid, interfaces: [interface()]}]}`, replacing
  what that agent reported before.
  """
  @spec put(String.t(), map(), DateTime.t()) :: :ok
  def put(agent_id, %{vms: vms}, now \\ DateTime.utc_now()) do
    for {{^agent_id, _uuid} = key, _entry} <- :ets.tab2list(@table), do: :ets.delete(@table, key)

    for %{vm_uuid: uuid, interfaces: interfaces} <- vms, is_binary(uuid), uuid != "" do
      :ets.insert(@table, {{agent_id, uuid}, %{interfaces: interfaces, received_at: now}})
    end

    :ok
  end

  @doc "The interfaces of a VM with their addresses, or `[]` when none are known."
  @spec get(String.t(), String.t(), DateTime.t()) :: [interface()]
  def get(agent_id, vm_uuid, now \\ DateTime.utc_now()) do
    case :ets.lookup(@table, {agent_id, vm_uuid}) do
      [{_key, %{interfaces: interfaces, received_at: at}}] ->
        if DateTime.diff(now, at) <= @stale_after, do: interfaces, else: []

      [] ->
        []
    end
  rescue
    ArgumentError -> []
  end

  @doc "Every IP of a VM, in the order of its interfaces."
  @spec ips(String.t(), String.t(), DateTime.t()) :: [String.t()]
  def ips(agent_id, vm_uuid, now \\ DateTime.utc_now()) do
    for i <- get(agent_id, vm_uuid, now), a <- i.addresses, do: a.ip
  end

  @spec delete(String.t(), String.t()) :: :ok
  def delete(agent_id, vm_uuid) do
    :ets.delete(@table, {agent_id, vm_uuid})
    :ok
  end
end
