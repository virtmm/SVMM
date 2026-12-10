defmodule Svmm.AdoptionTest do
  use ExUnit.Case, async: false

  alias Svmm.Agents.{Event, Ingress}
  alias Svmm.{Adoption, Inventory, Workloads}

  setup do
    Application.put_env(:svmm_topology, :default_cluster, true)
    on_exit(fn -> Application.put_env(:svmm_topology, :default_cluster, false) end)
    Svmm.Topology.ensure_default_cluster()

    tag = Base.encode16(:crypto.strong_rand_bytes(4), case: :lower)
    {:ok, cluster} = Inventory.create_cluster("imp-" <> tag)

    on_exit(fn ->
      for {uuid, _} <- Workloads.all(), String.contains?(uuid, tag), do: Workloads.unmark(uuid)

      for prefix <- ~w(topology/hosts/ topology/connections/ topology/vms/ topology/clusters/),
          {key, _v, _vsn} <- Enum.to_list(EKV.scan(:svmm_cluster, prefix)) do
        EKV.delete(:svmm_cluster, key)
      end
    end)

    {:ok, tag: tag, cluster: cluster}
  end

  defp ingest(kind, agent, payload),
    do:
      Ingress.handle(%Event{
        kind: kind,
        agent_id: agent,
        payload: payload,
        received_at: DateTime.utc_now()
      })

  defp host(tag, name, opts \\ []) do
    agent = "svma-#{name}-#{tag}"
    uuid = "host-#{name}-#{tag}"

    ingest(:registration, agent, %{
      connection_type: :system,
      user: "",
      agent_version: "0.2.0",
      host: %{uuid: uuid, hostname: uuid, os: %{}, cpu_model: "EPYC", cpu_count: 4}
    })

    if Keyword.get(opts, :report, true) do
      ingest(:host_resources, agent, %{
        networks: [net("default", "virbr0")] ++ Keyword.get(opts, :networks, []),
        pools: [
          %{
            name: "images",
            uuid: "p-#{name}",
            active: true,
            persistent: true,
            autostart: true,
            type: Keyword.get(opts, :pool_type, "dir"),
            path: "/var/lib/libvirt/images",
            capacity_bytes: 1000,
            allocation_bytes: 10,
            volume_count: 0
          }
        ]
      })
    end

    {agent, uuid}
  end

  defp net(name, bridge) do
    %{
      name: name,
      uuid: "n-" <> name,
      active: true,
      persistent: true,
      autostart: true,
      bridge: bridge,
      forward_mode: "nat",
      address: "192.168.122.1/24",
      dhcp: true
    }
  end

  defp vm(agent, uuid, opts \\ []) do
    mac =
      Keyword.get(
        opts,
        :mac,
        ("52:54:00:" <> String.slice(Base.encode16(uuid), 0, 8)) |> format_mac()
      )

    xml = """
    <domain type='kvm'><name>#{uuid}</name><uuid>#{uuid}</uuid><devices>
      <disk type='file' device='disk'><source file='#{Keyword.get(opts, :disk, "/var/lib/libvirt/images/#{uuid}.qcow2")}'/><target dev='vda'/></disk>
      <interface type='network'><mac address='#{mac}'/><source network='#{Keyword.get(opts, :network, "default")}'/></interface>
      #{Keyword.get(opts, :extra, "")}
    </devices></domain>
    """

    ingest(:vm, agent, %{
      change: :added,
      uuid: uuid,
      name: uuid,
      state: Keyword.get(opts, :state, :shutoff),
      vcpus: 1,
      memory_bytes: 1024,
      snapshot_count: Keyword.get(opts, :snapshots, 0),
      xml: xml
    })
  end

  defp format_mac(s), do: s |> String.slice(0, 17) |> String.replace(~r/[^0-9A-F:]/, "0")

  test "ordinary VMs are adopted, the doubtful ones held with why", %{tag: tag, cluster: c} do
    {a, h} = host(tag, "a")
    vm(a, "ok-#{tag}")
    vm(a, "pci-#{tag}", extra: "<hostdev mode='subsystem' type='pci'/>")
    vm(a, "odd-#{tag}", state: :crashed)
    :ok = Inventory.assign_host(h, c.id)

    assert %{adopt: [%{uuid: "ok-" <> _}], held: held} = Adoption.plan(h)

    assert Enum.sort(Enum.map(held, &{&1.name, &1.reasons})) ==
             Enum.sort([{"pci-#{tag}", [:passthrough]}, {"odd-#{tag}", [:unsettled]}])

    assert {:ok, %{adopted: 1, held: [_, _]}} = Inventory.import_host(h, c.id, by: "ana")
    assert %{source: :adopted, by: "ana", via: :import} = Workloads.get("ok-#{tag}")
    assert Workloads.get("pci-#{tag}") == nil

    # Nothing to adopt twice.
    assert %{adopted: 0} = Adoption.import_host(h)

    # An adopted VM can be released, one that was only held cannot.
    assert :ok = Inventory.unadopt_vm(a, "ok-#{tag}")
    assert {:error, :not_adopted} = Inventory.unadopt_vm(a, "pci-#{tag}")
    assert {:error, :not_found} = Inventory.unadopt_vm(a, "nope")
  end

  test "a VM that could not move to another host of the cluster is held", %{tag: tag, cluster: c} do
    {a, ha} = host(tag, "a")
    {_b, hb} = host(tag, "b")
    vm(a, "loc-#{tag}")
    vm(a, "net-#{tag}", network: "only-a", disk: "/shared/x.qcow2")
    :ok = Inventory.assign_host(hb, c.id)
    :ok = Inventory.assign_host(ha, c.id)

    %{held: held} = Adoption.plan(ha)
    by_name = Map.new(held, &{&1.name, &1.reasons})
    assert :local_storage in by_name["loc-#{tag}"]
    assert :missing_network in by_name["net-#{tag}"]
  end

  test "the same UUID or MAC on another host holds the VM", %{tag: tag, cluster: c} do
    {a, ha} = host(tag, "a")
    {b, _hb} = host(tag, "b")
    vm(a, "dup-#{tag}", mac: "52:54:00:aa:bb:cc")
    vm(b, "other-#{tag}", mac: "52:54:00:AA:BB:CC")
    :ok = Inventory.assign_host(ha, c.id)

    assert %{held: [%{reasons: reasons}]} = Adoption.plan(ha)
    assert :duplicate_identity in reasons
  end

  test "a host that has not reported holds everything; Default and no cluster adopt nothing",
       %{tag: tag, cluster: c} do
    {a, h} = host(tag, "a", report: false)
    vm(a, "x-#{tag}")
    :ok = Inventory.assign_host(h, c.id)
    assert %{adopt: [], held: [%{reasons: [:host_not_reported]}]} = Adoption.plan(h)

    :ok = Inventory.assign_host(h, Svmm.Topology.default_cluster_id())
    assert %{adopt: [], held: []} = Adoption.plan(h)

    :ok = Inventory.assign_host(h, nil)
    assert %{adopt: [], held: []} = Adoption.plan(h)

    assert {:ok, %{adopted: 0, held: []}} = Inventory.import_host(h, c.id, adopt: false)
  end

  test "a VM with snapshots is held only when the cluster has other hosts", %{
    tag: tag,
    cluster: c
  } do
    {a, ha} = host(tag, "a", pool_type: "netfs")
    vm(a, "snap-#{tag}", snapshots: 2)
    vm(a, "plain-#{tag}")
    :ok = Inventory.assign_host(ha, c.id)

    # Alone in its cluster, nothing could need to move.
    assert %{adopt: adopt, held: []} = Adoption.plan(ha)
    assert length(adopt) == 2

    {_b, hb} = host(tag, "b", pool_type: "netfs")
    :ok = Inventory.assign_host(hb, c.id)

    assert %{adopt: [%{uuid: "plain-" <> _}], held: [%{name: name, reasons: reasons}]} =
             Adoption.plan(ha)

    assert name == "snap-#{tag}"
    assert :has_snapshots in reasons
    assert Adoption.reason_text(:has_snapshots) =~ "snapshots"
  end
end
