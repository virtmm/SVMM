defmodule Svmm.Agents.VmAddressesTest do
  use ExUnit.Case, async: false

  alias Svmm.Agents.{Event, HostResources, Ingress, VmAddresses}

  @t0 ~U[2026-01-01 00:00:00Z]

  defp iface(mac, ip, source),
    do: %{
      name: "eth0",
      mac: mac,
      addresses: [%{ip: ip, prefix: 24, family: "ipv4", source: source}]
    }

  test "a report replaces the previous one of its agent only" do
    a = "addr-a-#{System.unique_integer([:positive])}"
    b = "addr-b-#{System.unique_integer([:positive])}"

    :ok =
      VmAddresses.put(
        a,
        %{vms: [%{vm_uuid: "v1", interfaces: [iface("aa", "10.0.0.1", "lease")]}]},
        @t0
      )

    :ok =
      VmAddresses.put(
        b,
        %{vms: [%{vm_uuid: "v9", interfaces: [iface("bb", "10.0.0.9", "arp")]}]},
        @t0
      )

    assert VmAddresses.ips(a, "v1", @t0) == ["10.0.0.1"]

    # The next report of agent a no longer has v1: it is gone. Agent b is untouched.
    :ok =
      VmAddresses.put(
        a,
        %{vms: [%{vm_uuid: "v2", interfaces: [iface("cc", "10.0.0.2", "agent")]}]},
        @t0
      )

    assert VmAddresses.get(a, "v1", @t0) == []
    assert [%{mac: "cc"}] = VmAddresses.get(a, "v2", @t0)
    assert VmAddresses.ips(b, "v9", @t0) == ["10.0.0.9"]
  end

  test "an entry nobody refreshed reads as absent" do
    a = "addr-stale-#{System.unique_integer([:positive])}"

    :ok =
      VmAddresses.put(
        a,
        %{vms: [%{vm_uuid: "v", interfaces: [iface("aa", "10.0.0.1", "lease")]}]},
        @t0
      )

    assert VmAddresses.get(a, "v", DateTime.add(@t0, VmAddresses.stale_after())) != []
    assert VmAddresses.get(a, "v", DateTime.add(@t0, VmAddresses.stale_after() + 1)) == []
  end

  test "ingress stores addresses, and devices and interfaces of the host report" do
    agent = "addr-ingress-#{System.unique_integer([:positive])}"
    now = DateTime.utc_now()

    Ingress.handle(%Event{
      kind: :vm_addresses,
      agent_id: agent,
      received_at: now,
      payload: %{vms: [%{vm_uuid: "v", interfaces: [iface("aa", "10.0.0.7", "agent")]}]}
    })

    assert VmAddresses.ips(agent, "v", now) == ["10.0.0.7"]

    Ingress.handle(%Event{
      kind: :host_resources,
      agent_id: agent,
      received_at: now,
      payload: %{
        networks: [],
        pools: [],
        devices: [%{address: "0000:01:00.0", iommu_group: 14}],
        interfaces: [%{name: "br0", kind: "bridge"}]
      }
    })

    assert %{devices: [%{iommu_group: 14}], interfaces: [%{kind: "bridge"}]} =
             HostResources.get(agent)

    # An older agent sends neither.
    Ingress.handle(%Event{
      kind: :host_resources,
      agent_id: agent,
      received_at: now,
      payload: %{networks: [], pools: []}
    })

    assert %{devices: [], interfaces: []} = HostResources.get(agent)
  end
end
