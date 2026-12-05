defmodule Svmm.ClusterCheck do
  @moduledoc """
  Does the cluster's networking and storage add up?

  A VM can only start, or move, on a host that has the network and the storage it uses. With
  SVMM that is checked once for the whole cluster instead of host by host: the virtual
  networks, bridges and storage pools every host reported are compared with each other and
  with what the VMs use.

  `check/2` is a pure function over the hosts and VMs of `Svmm.Inventory`; `for_cluster/2`
  reads them. The result is a list of findings, worst first:

      %{severity: :error | :warning | :info, kind: atom(), subject: String.t(),
        message: String.t(), hosts: [host_uuid]}

  `:error` means something that will fail (a VM that cannot start where it should), `:warning`
  something that is probably wrong or about to be, `:info` something worth knowing.

  Only what each host's *system* connection reports counts: a session connection sees the
  networks and pools of one user, not of the machine. A host that has not reported yet is a
  finding of its own, not an assumption that it has nothing.
  """

  alias Svmm.Inventory
  alias Svmm.VmDevices

  @type finding :: %{
          severity: :error | :warning | :info,
          kind: atom(),
          subject: String.t(),
          message: String.t(),
          hosts: [String.t()]
        }

  # Pool types whose data is shared by every host that defines them the same way.
  @shared_pool_types ~w(netfs iscsi iscsi-direct rbd gluster sheepdog zfs)
  # A pool with less free space than this share of its capacity is a warning, half of it an error.
  @low_free 0.10

  @doc "The findings of a cluster, computed from the current inventory."
  @spec for_cluster(String.t(), DateTime.t()) :: [finding()]
  def for_cluster(cluster_id, now \\ DateTime.utc_now()) do
    hosts = Enum.filter(Inventory.list_hosts(now), &(&1.cluster_id == cluster_id))
    uuids = MapSet.new(hosts, & &1.uuid)
    vms = Enum.filter(Inventory.list_vms(now), &MapSet.member?(uuids, &1.host_uuid))
    check(hosts, vms)
  end

  @doc "The findings for these host and VM views (see `Svmm.Inventory`)."
  @spec check([map()], [map()]) :: [finding()]
  def check(hosts, vms) do
    views = Enum.map(hosts, &view/1)
    reported = Enum.filter(views, & &1.reported?)
    uses = vm_uses(vms)

    (not_reported(views) ++
       network_findings(reported, uses) ++
       bridge_findings(reported, uses) ++
       pool_findings(reported) ++
       local_storage_findings(reported, uses))
    |> Enum.sort_by(&{severity_rank(&1.severity), &1.kind, &1.subject})
  end

  defp severity_rank(:error), do: 0
  defp severity_rank(:warning), do: 1
  defp severity_rank(:info), do: 2

  # --- what each host reports ---

  defp view(host) do
    conn =
      host.connections
      |> Enum.filter(&(&1.connection_type == :system and &1.resources != nil))
      |> Enum.sort_by(&{not &1.alive?, &1.agent_id})
      |> List.first()

    res = (conn && conn.resources) || %{}

    %{
      uuid: host.uuid,
      name: host_name(host),
      alive?: host.alive?,
      reported?: conn != nil,
      networks: Map.get(res, :networks, []),
      pools: Map.get(res, :pools, []),
      interfaces: Map.get(res, :interfaces, [])
    }
  end

  defp host_name(host) do
    case Map.get(host, :hostname) do
      name when name in [nil, ""] -> host.uuid
      name -> name
    end
  end

  defp not_reported(views) do
    for %{reported?: false} = v <- views do
      finding(
        :warning,
        :not_reported,
        v.name,
        "#{v.name} has not reported its networks and storage through a system connection, so it cannot be checked.",
        [v.uuid]
      )
    end
  end

  # --- what the VMs use ---

  # %{vm, host, networks: [name], bridges: [name], disks: [path]}
  defp vm_uses(vms) do
    Enum.map(vms, fn vm ->
      {nics, disks} =
        case VmDevices.parse(vm.xml) do
          {:ok, d} -> {d.interfaces, d.disks}
          _ -> {[], []}
        end

      %{
        vm: vm,
        networks: for(n <- nics, n.type == "network", n.source != "", do: n.source),
        bridges: for(n <- nics, n.type == "bridge", n.source != "", do: n.source),
        disks: for(d <- disks, d.source != "", do: d.source)
      }
    end)
  end

  # --- virtual networks ---

  defp network_findings(views, uses) do
    names = views |> Enum.flat_map(& &1.networks) |> Enum.map(& &1.name) |> Enum.uniq()

    # A network a VM uses that no host defines is also missing: it is a host-by-host fact.
    wanted = uses |> Enum.flat_map(& &1.networks) |> Enum.uniq()

    Enum.flat_map(Enum.uniq(names ++ wanted), fn name ->
      having = for v <- views, n <- v.networks, n.name == name, do: {v, n}
      missing = views -- Enum.map(having, &elem(&1, 0))

      missing_findings(name, missing, having, uses) ++
        mismatch_findings(name, having) ++
        inactive_findings(name, having, uses)
    end)
  end

  defp missing_findings(_name, [], _having, _uses), do: []

  defp missing_findings(name, missing, having, uses) do
    stuck = vms_using(uses, :networks, name, missing)

    base =
      finding(
        if(stuck == [], do: :warning, else: :error),
        :network_missing,
        name,
        "Network #{name} is not defined on #{names(missing)}" <>
          if(having == [], do: ".", else: ", but is on #{names(Enum.map(having, &elem(&1, 0)))}.") <>
          stuck_text(stuck),
        Enum.map(missing, & &1.uuid)
      )

    [base]
  end

  defp mismatch_findings(name, having) do
    for {key, label} <- [forward_mode: "mode", address: "address", bridge: "bridge name"],
        values = having |> Enum.map(fn {_v, n} -> Map.get(n, key, "") end) |> Enum.uniq(),
        length(values) > 1 do
      by_value =
        having
        |> Enum.group_by(fn {_v, n} -> Map.get(n, key, "") end, fn {v, _n} -> v.name end)
        |> Enum.map_join("; ", fn {value, hosts} ->
          "#{show(value)} on #{Enum.join(hosts, ", ")}"
        end)

      finding(
        # A different bridge name is harmless for a NAT network; a different address is not.
        if(key == :bridge, do: :info, else: :warning),
        :network_differs,
        name,
        "Network #{name} has a different #{label} per host: #{by_value}.",
        Enum.map(having, fn {v, _n} -> v.uuid end)
      )
    end
  end

  defp inactive_findings(name, having, uses) do
    for {v, n} <- having, not n.active do
      stuck = vms_using(uses, :networks, name, [v])

      finding(
        if(stuck == [], do: :warning, else: :error),
        :network_inactive,
        name,
        "Network #{name} is not active on #{v.name}." <> stuck_text(stuck),
        [v.uuid]
      )
    end
  end

  # --- host bridges ---

  defp bridge_findings(views, uses) do
    wanted = uses |> Enum.flat_map(& &1.bridges) |> Enum.uniq()

    Enum.flat_map(wanted, fn bridge ->
      present =
        for v <- views, i <- v.interfaces, i.name == bridge and i.kind == "bridge", do: {v, i}

      missing = views -- Enum.map(present, &elem(&1, 0))
      stuck = vms_using(uses, :bridges, bridge, missing)

      missing_f =
        if missing == [] or v_without_interfaces?(missing) do
          []
        else
          [
            finding(
              if(stuck == [], do: :warning, else: :error),
              :bridge_missing,
              bridge,
              "Bridge #{bridge} does not exist on #{names(missing)}." <> stuck_text(stuck),
              Enum.map(missing, & &1.uuid)
            )
          ]
        end

      missing_f ++ bridge_state_findings(bridge, present)
    end)
  end

  # An agent that does not report host interfaces tells nothing about bridges.
  defp v_without_interfaces?(views), do: Enum.all?(views, &(&1.interfaces == []))

  defp bridge_state_findings(bridge, present) do
    down =
      for {v, i} <- present, not i.link_up do
        finding(:warning, :bridge_down, bridge, "Bridge #{bridge} is down on #{v.name}.", [v.uuid])
      end

    no_uplink =
      for {v, _i} <- present, not uplink?(v, bridge) do
        finding(
          :warning,
          :bridge_no_uplink,
          bridge,
          "Bridge #{bridge} on #{v.name} has no physical port: its VMs cannot reach VMs on other hosts.",
          [v.uuid]
        )
      end

    mtus = present |> Enum.map(fn {_v, i} -> i.mtu end) |> Enum.reject(&(&1 == 0)) |> Enum.uniq()

    mtu =
      if length(mtus) > 1 do
        [
          finding(
            :warning,
            :bridge_mtu,
            bridge,
            "Bridge #{bridge} has a different MTU per host (#{Enum.join(Enum.sort(mtus), ", ")}): large packets between VMs of different hosts can be dropped.",
            Enum.map(present, fn {v, _i} -> v.uuid end)
          )
        ]
      else
        []
      end

    down ++ no_uplink ++ mtu
  end

  # A bridge has an uplink when a physical interface, bond or VLAN is one of its ports.
  defp uplink?(view, bridge) do
    Enum.any?(view.interfaces, &(&1.master == bridge and &1.kind in ["physical", "bond", "vlan"]))
  end

  # --- storage pools ---

  defp pool_findings(views) do
    names = views |> Enum.flat_map(& &1.pools) |> Enum.map(& &1.name) |> Enum.uniq()

    Enum.flat_map(names, fn name ->
      having = for v <- views, p <- v.pools, p.name == name, do: {v, p}
      missing = views -- Enum.map(having, &elem(&1, 0))
      shared? = Enum.any?(having, fn {_v, p} -> p.type in @shared_pool_types end)

      missing_f =
        if missing != [] and (shared? or length(having) > 1) do
          [
            finding(
              if(shared?, do: :warning, else: :info),
              :pool_missing,
              name,
              "Storage pool #{name} is not defined on #{names(missing)}, but is on #{names(Enum.map(having, &elem(&1, 0)))}." <>
                if(shared?, do: " A VM using it cannot start or move there.", else: ""),
              Enum.map(missing, & &1.uuid)
            )
          ]
        else
          []
        end

      missing_f ++ pool_mismatch(name, having) ++ pool_state(name, having)
    end)
  end

  defp pool_mismatch(name, having) do
    for {key, label} <- [type: "type", source: "source", path: "target path"],
        values = having |> Enum.map(fn {_v, p} -> Map.get(p, key, "") end) |> Enum.uniq(),
        length(values) > 1,
        # A directory path may legitimately differ per host when the pool is local.
        key != :path or Enum.any?(having, fn {_v, p} -> p.type in @shared_pool_types end) do
      by_value =
        having
        |> Enum.group_by(fn {_v, p} -> Map.get(p, key, "") end, fn {v, _p} -> v.name end)
        |> Enum.map_join("; ", fn {value, hosts} ->
          "#{show(value)} on #{Enum.join(hosts, ", ")}"
        end)

      finding(
        if(key == :path, do: :warning, else: severity_for(key)),
        :pool_differs,
        name,
        "Storage pool #{name} has a different #{label} per host: #{by_value}.",
        Enum.map(having, fn {v, _p} -> v.uuid end)
      )
    end
  end

  defp severity_for(:type), do: :error
  defp severity_for(:source), do: :error

  defp pool_state(name, having) do
    Enum.flat_map(having, fn {v, p} ->
      inactive =
        if p.active,
          do: [],
          else: [
            finding(
              :warning,
              :pool_inactive,
              name,
              "Storage pool #{name} is not active on #{v.name}.",
              [v.uuid]
            )
          ]

      inactive ++ pool_space(name, v, p)
    end)
  end

  defp pool_space(name, v, p) do
    cap = Map.get(p, :capacity_bytes)
    avail = Map.get(p, :available_bytes)

    if p.active and is_number(cap) and cap > 0 and is_number(avail),
      do: pool_free(name, v, avail / cap),
      else: []
  end

  defp pool_free(name, v, free) do
    cond do
      free < @low_free / 2 ->
        [space_finding(:error, name, v, free)]

      free < @low_free ->
        [space_finding(:warning, name, v, free)]

      true ->
        []
    end
  end

  defp space_finding(severity, name, v, free) do
    finding(
      severity,
      :pool_space,
      name,
      "Storage pool #{name} on #{v.name} has only #{Float.round(free * 100, 1)}% free.",
      [v.uuid]
    )
  end

  # VMs whose disks are only on pools that are local to their host cannot move without
  # copying their disks.
  defp local_storage_findings(views, uses) do
    by_host = Map.new(views, &{&1.uuid, &1})

    local =
      for u <- uses,
          view = by_host[u.vm.host_uuid],
          view != nil,
          u.disks != [],
          Enum.all?(u.disks, &local_path?(view.pools, &1)),
          do: u.vm.name

    if local == [] do
      []
    else
      [
        finding(
          :info,
          :local_storage,
          "#{length(local)} VM#{if length(local) == 1, do: "", else: "s"}",
          "#{Enum.join(Enum.take(local, 10), ", ")}#{if length(local) > 10, do: ", ...", else: ""}: " <>
            "all disks are on storage that only one host has, so the VM cannot move without copying them.",
          []
        )
      ]
    end
  end

  # A disk is local unless it is in a shared-type pool of its host.
  defp local_path?(pools, path) do
    case Enum.find(pools, &(&1.path not in [nil, ""] and under?(path, &1.path))) do
      nil -> true
      pool -> pool.type not in @shared_pool_types
    end
  end

  defp under?(path, dir),
    do: path == dir or String.starts_with?(path, String.trim_trailing(dir, "/") <> "/")

  # --- helpers ---

  defp vms_using(uses, key, name, views) do
    uuids = MapSet.new(views, & &1.uuid)

    for u <- uses,
        name in Map.fetch!(u, key),
        MapSet.member?(uuids, u.vm.host_uuid),
        do: u.vm.name
  end

  # The VMs that already sit on a host lacking the network are the problem now; VMs of
  # other hosts only could not move there.
  defp stuck_text([]), do: ""

  defp stuck_text(vms),
    do:
      " VM#{if length(vms) == 1, do: "", else: "s"} #{Enum.join(Enum.take(vms, 5), ", ")} use it there."

  defp names(views), do: views |> Enum.map(& &1.name) |> Enum.sort() |> Enum.join(", ")

  defp show(""), do: "none"
  defp show(value), do: to_string(value)

  defp finding(severity, kind, subject, message, hosts),
    do: %{severity: severity, kind: kind, subject: subject, message: message, hosts: hosts}
end
