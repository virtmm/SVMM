defmodule Svmm.ClusterCheckTest do
  use ExUnit.Case, async: true

  alias Svmm.ClusterCheck

  defp net(name, opts \\ []) do
    %{
      name: name,
      active: Keyword.get(opts, :active, true),
      forward_mode: Keyword.get(opts, :mode, "nat"),
      address: Keyword.get(opts, :address, "192.168.122.1/24"),
      bridge: Keyword.get(opts, :bridge, "virbr0")
    }
  end

  defp pool(name, opts \\ []) do
    %{
      name: name,
      active: Keyword.get(opts, :active, true),
      type: Keyword.get(opts, :type, "dir"),
      source: Keyword.get(opts, :source, ""),
      path: Keyword.get(opts, :path, "/var/lib/libvirt/images"),
      capacity_bytes: Keyword.get(opts, :capacity, 1000),
      available_bytes: Keyword.get(opts, :available, 500)
    }
  end

  defp iface(name, kind, opts \\ []) do
    %{
      name: name,
      kind: kind,
      link_up: Keyword.get(opts, :up, true),
      mtu: Keyword.get(opts, :mtu, 1500),
      master: Keyword.get(opts, :master, "")
    }
  end

  defp host(uuid, opts) do
    resources =
      if opts[:report] == false,
        do: nil,
        else: %{
          networks: Keyword.get(opts, :networks, []),
          pools: Keyword.get(opts, :pools, []),
          interfaces: Keyword.get(opts, :interfaces, [])
        }

    %{
      uuid: uuid,
      hostname: uuid,
      alive?: true,
      connections: [
        %{agent_id: "a-" <> uuid, connection_type: :system, alive?: true, resources: resources}
      ]
    }
  end

  defp vm(name, host_uuid, devices) do
    %{
      name: name,
      host_uuid: host_uuid,
      xml: "<domain type='kvm'><name>#{name}</name><devices>#{devices}</devices></domain>"
    }
  end

  defp nic(type, source),
    do:
      "<interface type='#{type}'><source #{if type == "network", do: "network", else: "bridge"}='#{source}'/></interface>"

  defp disk(path),
    do: "<disk type='file' device='disk'><source file='#{path}'/><target dev='vda'/></disk>"

  defp kinds(findings), do: Enum.map(findings, & &1.kind)

  test "a consistent cluster has no findings" do
    h = fn id -> host(id, networks: [net("default")], pools: [pool("default")]) end
    assert ClusterCheck.check([h.("a"), h.("b")], []) == []
  end

  test "a host that has not reported is a finding, not an empty host" do
    findings = ClusterCheck.check([host("a", report: false), host("b", networks: [net("n")])], [])
    assert [%{kind: :not_reported, hosts: ["a"]}] = findings
  end

  test "a missing network is an error when a VM uses it there" do
    hosts = [host("a", networks: [net("lan")]), host("b", networks: [])]
    vms = [vm("web", "b", nic("network", "lan"))]

    assert [%{severity: :error, kind: :network_missing, hosts: ["b"], message: msg}] =
             ClusterCheck.check(hosts, vms)

    assert msg =~ "lan is not defined on b"
    assert msg =~ "web"

    # With no VM using it, only a warning.
    assert [%{severity: :warning, kind: :network_missing}] = ClusterCheck.check(hosts, [])
  end

  test "a network that differs between hosts, or is not active, is reported" do
    hosts = [
      host("a", networks: [net("lan", address: "10.0.0.1/24")]),
      host("b", networks: [net("lan", address: "10.0.1.1/24", active: false)])
    ]

    findings = ClusterCheck.check(hosts, [])
    assert :network_differs in kinds(findings)
    assert :network_inactive in kinds(findings)
    assert Enum.find(findings, &(&1.kind == :network_differs)).message =~ "10.0.1.1/24 on b"

    # A different bridge name alone is only information.
    bridge = [
      host("a", networks: [net("n", bridge: "virbr0")]),
      host("b", networks: [net("n", bridge: "virbr1")])
    ]

    assert [%{severity: :info, kind: :network_differs}] = ClusterCheck.check(bridge, [])
  end

  test "bridges: missing, down, without a physical port, and a different MTU" do
    hosts = [
      host("a",
        interfaces: [iface("br0", "bridge", mtu: 9000), iface("eno1", "physical", master: "br0")]
      ),
      host("b", interfaces: [iface("br0", "bridge", up: false, mtu: 1500)]),
      host("c", interfaces: [iface("eno1", "physical")])
    ]

    vms = [vm("db", "c", nic("bridge", "br0"))]
    findings = ClusterCheck.check(hosts, vms)

    assert %{severity: :error, hosts: ["c"]} = Enum.find(findings, &(&1.kind == :bridge_missing))
    assert %{hosts: ["b"]} = Enum.find(findings, &(&1.kind == :bridge_down))
    assert %{hosts: ["b"]} = Enum.find(findings, &(&1.kind == :bridge_no_uplink))
    assert %{message: msg} = Enum.find(findings, &(&1.kind == :bridge_mtu))
    assert msg =~ "1500, 9000"
    # Host a has an uplink and is fine.
    refute Enum.any?(findings, &(&1.kind == :bridge_no_uplink and "a" in &1.hosts))
  end

  test "an agent that reports no interfaces says nothing about bridges" do
    hosts = [host("a", interfaces: [iface("br0", "bridge")]), host("b", interfaces: [])]
    findings = ClusterCheck.check(hosts, [vm("x", "a", nic("bridge", "br0"))])
    refute :bridge_missing in kinds(findings)
  end

  test "shared pools must be the same everywhere; a local pool of the same name is only information" do
    nfs = fn src -> pool("shared", type: "netfs", source: src, path: "/mnt/shared") end

    hosts = [
      host("a", pools: [nfs.("nas:/export")]),
      host("b", pools: [nfs.("other:/export")]),
      host("c", pools: [])
    ]

    findings = ClusterCheck.check(hosts, [])
    assert %{severity: :warning, hosts: ["c"]} = Enum.find(findings, &(&1.kind == :pool_missing))
    assert %{severity: :error, message: msg} = Enum.find(findings, &(&1.kind == :pool_differs))
    assert msg =~ "nas:/export on a"

    local = [
      host("a", pools: [pool("images")]),
      host("b", pools: [pool("images")]),
      host("c", pools: [])
    ]

    assert [%{severity: :info, kind: :pool_missing, hosts: ["c"]}] = ClusterCheck.check(local, [])

    # A pool only one host has is that host's own business.
    assert [] = ClusterCheck.check([host("a", pools: [pool("images")]), host("b", pools: [])], [])
  end

  test "an inactive or nearly full pool is reported" do
    hosts = [
      host("a", pools: [pool("p", active: false)]),
      host("b", pools: [pool("p", available: 80)]),
      host("c", pools: [pool("p", available: 30)])
    ]

    findings = ClusterCheck.check(hosts, [])
    assert %{hosts: ["a"]} = Enum.find(findings, &(&1.kind == :pool_inactive))
    spaces = Enum.filter(findings, &(&1.kind == :pool_space))
    assert Enum.map(spaces, & &1.severity) |> Enum.sort() == [:error, :warning]
  end

  test "VMs whose disks are only on host-local storage are listed once" do
    hosts = [
      host("a",
        pools: [
          pool("local", path: "/var/lib/images"),
          pool("nas", type: "netfs", path: "/mnt/nas")
        ]
      )
    ]

    vms = [
      vm("on-local", "a", disk("/var/lib/images/a.qcow2")),
      vm("on-nas", "a", disk("/mnt/nas/b.qcow2"))
    ]

    assert [%{severity: :info, kind: :local_storage, message: msg}] =
             Enum.filter(ClusterCheck.check(hosts, vms), &(&1.kind == :local_storage))

    assert msg =~ "on-local"
    refute msg =~ "on-nas"
  end

  test "findings are sorted worst first" do
    hosts = [host("a", networks: [net("lan")]), host("b", networks: [])]
    findings = ClusterCheck.check(hosts, [vm("web", "b", nic("network", "lan"))])
    assert hd(findings).severity == :error
  end

  describe "duplicate addresses" do
    defp mac_nic(mac),
      do: "<interface type='network'><mac address='#{mac}'/><source network='n'/></interface>"

    defp placed(vm, agent, uuid, extra \\ %{}),
      do: Map.merge(vm, Map.merge(%{agent_id: agent, uuid: uuid}, extra))

    test "one MAC in two VMs is a warning, whatever its case" do
      hosts = [host("a", networks: [net("n")]), host("b", networks: [net("n")])]

      vms = [
        placed(vm("one", "a", mac_nic("52:54:00:AA:00:01")), "a-a", "1"),
        placed(vm("two", "b", mac_nic("52:54:00:aa:00:01")), "a-b", "2"),
        placed(vm("alone", "b", mac_nic("52:54:00:aa:00:02")), "a-b", "3")
      ]

      assert [%{severity: :warning, kind: :duplicate_mac, subject: "52:54:00:aa:00:01"} = f] =
               Enum.filter(ClusterCheck.check(hosts, vms), &(&1.kind == :duplicate_mac))

      assert f.message =~ "one, two"
      assert Enum.sort(f.hosts) == ["a", "b"]
    end

    test "one IP in two VMs is a warning; loopback, link-local and session VMs are ignored" do
      hosts = [host("a", networks: [net("n")])]

      vms = [
        placed(vm("one", "a", ""), "a-a", "1"),
        placed(vm("two", "a", ""), "a-a", "2"),
        placed(vm("sess", "a", ""), "a-s", "3", %{connection_type: :session}),
        placed(vm("sess2", "a", ""), "a-s", "4", %{connection_type: :session})
      ]

      ips = %{
        {"a-a", "1"} => ["10.0.0.5", "127.0.0.1", "fe80::1"],
        {"a-a", "2"} => ["10.0.0.5", "127.0.0.1", "fe80::1"],
        {"a-s", "3"} => ["10.0.2.15"],
        {"a-s", "4"} => ["10.0.2.15"]
      }

      assert [%{kind: :duplicate_ip, subject: "10.0.0.5", message: msg}] =
               ClusterCheck.check(hosts, vms, ips: ips)

      assert msg =~ "one, two"
      assert ClusterCheck.check(hosts, vms) == []
    end
  end

  describe "pool over-commit" do
    @gib 1_073_741_824

    test "volumes adding up to more than the capacity are a warning, only for listed pools" do
      hosts = [
        host("a", pools: [pool("fast", capacity: 100 * @gib, available: 90 * @gib)]),
        host("b", pools: [pool("fast", capacity: 100 * @gib, available: 90 * @gib)])
      ]

      vols = [%{capacity_bytes: 80 * @gib}, %{capacity_bytes: 60 * @gib}]

      findings = ClusterCheck.check(hosts, [], volumes: %{{"a-a", "fast"} => vols})

      assert [%{kind: :pool_overcommit, severity: :warning, hosts: ["a"], message: msg}] =
               Enum.filter(findings, &(&1.kind == :pool_overcommit))

      assert msg =~ "140.0 GiB for a capacity of 100.0 GiB"

      ok = [%{capacity_bytes: 50 * @gib}]
      assert ClusterCheck.check(hosts, [], volumes: %{{"a-a", "fast"} => ok}) == []
      assert ClusterCheck.check(hosts, []) == []
    end
  end
end
