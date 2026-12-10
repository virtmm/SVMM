defmodule Svmm.Adoption do
  @moduledoc """
  Adopting the VMs of a host that was just put in a cluster.

  A VM SVMM did not make is `external`; adopting it makes it a workload of its cluster, with the
  cluster's policies. When a host is imported into a cluster, its external VMs are adopted at
  once, except those where adopting would promise something that may not be true. Those are
  *held*, still external, with the reasons, for an operator to look at:

    * `:host_not_reported`: the host has not reported its networks and storage yet, so nothing
      about its VMs can be checked (adopt them later, from the cluster page)
    * `:unsettled`: the VM's state is unknown or crashed
    * `:passthrough`: it uses a device of this host (`<hostdev>`), so it cannot run elsewhere
    * `:local_storage`: all its disks are on storage only this host has, and the cluster has
      other hosts
    * `:missing_network`: a network or bridge it uses is missing on another host of the cluster
    * `:duplicate_identity`: its UUID or a MAC address is also on a VM of another host
    * `:has_snapshots`: it has snapshots (kept in its disk images and libvirt metadata on this
      host, so they cannot move with it), and the cluster has other hosts

  The Default cluster has no cluster features, so nothing is adopted into it. Nothing here can see
  that another tool (oVirt, OpenStack, a script) manages the VM too.
  """

  alias Svmm.{ClusterCheck, Inventory, Workloads}

  @type held :: %{
          uuid: String.t(),
          agent_id: String.t(),
          name: String.t(),
          reasons: [atom()]
        }
  @type report :: %{adopted: non_neg_integer(), held: [held()]}

  @doc """
  Adopts what can be adopted among the external VMs of `host_uuid`, which must already be in its
  cluster. `by` is recorded as who did it. The adopted records say `via: :import`.
  """
  @spec import_host(String.t(), String.t() | nil) :: report()
  def import_host(host_uuid, by \\ nil) do
    %{adopt: adopt, held: held} = plan(host_uuid)

    for vm <- adopt,
        do: Workloads.mark(vm.uuid, :adopted, agent_id: vm.agent_id, by: by, via: :import)

    %{adopted: length(adopt), held: held}
  end

  @doc "What `import_host/2` would do, without doing it: `%{adopt: [vm], held: [held]}`."
  @spec plan(String.t()) :: %{adopt: [map()], held: [held()]}
  def plan(host_uuid) do
    hosts = Inventory.list_hosts()
    vms = Inventory.list_vms()

    case Enum.find(hosts, &(&1.uuid == host_uuid)) do
      %{cluster_id: cluster_id} = host when is_binary(cluster_id) ->
        if cluster_id == Svmm.Topology.default_cluster_id(),
          do: %{adopt: [], held: []},
          else: classify(host, hosts, vms)

      _ ->
        %{adopt: [], held: []}
    end
  end

  @doc "A reason of a held VM, in a sentence."
  @spec reason_text(atom()) :: String.t()
  def reason_text(:host_not_reported), do: "the host has not reported yet"
  def reason_text(:unsettled), do: "its state is unknown or crashed"
  def reason_text(:passthrough), do: "it uses a device of this host (passthrough)"
  def reason_text(:local_storage), do: "its disks are only on this host's storage"
  def reason_text(:missing_network), do: "a network or bridge it uses is missing on another host"
  def reason_text(:duplicate_identity), do: "its UUID or a MAC address is on a VM of another host"
  def reason_text(:has_snapshots), do: "it has snapshots, which stay on this host"
  def reason_text(other), do: to_string(other)

  defp classify(host, hosts, vms) do
    view = ClusterCheck.host_view(host)

    others =
      for h <- hosts, h.cluster_id == host.cluster_id, h.uuid != host.uuid do
        ClusterCheck.host_view(h)
      end

    candidates = for vm <- vms, vm.host_uuid == host.uuid, vm.origin == :external, do: vm

    {adopt, held} =
      candidates
      |> Enum.map(&{&1, reasons(&1, view, others, vms)})
      |> Enum.split_with(fn {_vm, reasons} -> reasons == [] end)

    %{
      adopt: Enum.map(adopt, &elem(&1, 0)),
      held:
        Enum.map(held, fn {vm, reasons} ->
          %{uuid: vm.uuid, agent_id: vm.agent_id, name: vm.name, reasons: reasons}
        end)
    }
  end

  defp reasons(_vm, %{reported?: false}, _others, _vms), do: [:host_not_reported]

  defp reasons(vm, view, others, vms) do
    ([unsettled(vm), passthrough(vm), duplicate(vm, vms), snapshots(vm, others)] ++
       ClusterCheck.vm_blockers(vm, view, others))
    |> Enum.filter(& &1)
    |> Enum.uniq()
  end

  defp unsettled(%{state: state}) when state in [:unknown, :crashed], do: :unsettled
  defp unsettled(_vm), do: nil

  defp snapshots(vm, [_ | _]),
    do: if(Map.get(vm, :snapshot_count, 0) > 0, do: :has_snapshots)

  defp snapshots(_vm, []), do: nil

  defp passthrough(%{xml: xml}) when is_binary(xml),
    do: if(String.contains?(xml, "<hostdev"), do: :passthrough)

  defp passthrough(_vm), do: nil

  defp duplicate(vm, vms) do
    macs = macs(vm)

    clash? =
      Enum.any?(vms, fn other ->
        other.host_uuid != vm.host_uuid and
          (other.uuid == vm.uuid or not MapSet.disjoint?(macs, macs(other)))
      end)

    if clash?, do: :duplicate_identity
  end

  defp macs(vm) do
    case Svmm.VmDevices.parse(vm.xml) do
      {:ok, d} ->
        for(
          i <- d.interfaces,
          i.mac not in [nil, ""],
          into: MapSet.new(),
          do: String.downcase(i.mac)
        )

      _ ->
        MapSet.new()
    end
  end
end
