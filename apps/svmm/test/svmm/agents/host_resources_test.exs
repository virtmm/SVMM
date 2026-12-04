defmodule Svmm.Agents.HostResourcesTest do
  use ExUnit.Case, async: false

  alias Svmm.Agents.{Event, HostResources, Ingress}

  @t0 ~U[2026-01-01 00:00:00Z]

  test "a report replaces the previous one and is kept per connection" do
    a = "res-agent-#{System.unique_integer([:positive])}"
    b = "res-agent-#{System.unique_integer([:positive])}"
    assert HostResources.get(a) == nil

    :ok = HostResources.put(a, %{networks: [%{name: "default"}, %{name: "old"}], pools: []}, @t0)
    :ok = HostResources.put(b, %{networks: [], pools: [%{name: "images"}]}, @t0)

    :ok =
      HostResources.put(a, %{networks: [%{name: "default"}], pools: []}, DateTime.add(@t0, 60))

    assert %{networks: [%{name: "default"}], reported_at: at} = HostResources.get(a)
    assert at == DateTime.add(@t0, 60)
    assert %{pools: [%{name: "images"}]} = HostResources.get(b)

    HostResources.delete(a)
    assert HostResources.get(a) == nil
    assert HostResources.get(b)
  end

  test "ingress stores it and the inventory shows it on the connection" do
    agent = "res-ingress-#{System.unique_integer([:positive])}"
    host = agent <> "-host"
    now = DateTime.utc_now()

    send_event = fn kind, payload ->
      Ingress.handle(%Event{kind: kind, agent_id: agent, payload: payload, received_at: now})
    end

    send_event.(:registration, %{connection_type: :system, host: %{uuid: host, hostname: "h"}})
    assert [%{resources: nil}] = Svmm.Inventory.get_host(host).connections

    send_event.(:host_resources, %{networks: [%{name: "default"}], pools: [%{name: "p"}]})

    assert [%{resources: %{networks: [%{name: "default"}], pools: [%{name: "p"}]}}] =
             Svmm.Inventory.get_host(host).connections

    EKV.delete(:svmm_cluster, "topology/connections/" <> agent)
    EKV.delete(:svmm_cluster, "topology/hosts/" <> host)
  end
end
