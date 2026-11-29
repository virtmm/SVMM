defmodule Svmm.Agents.IngressTest do
  use ExUnit.Case, async: false

  alias Svmm.Agents.{Event, Ingress, Registry}

  test "handle touches registry and broadcasts to PubSub" do
    Phoenix.PubSub.subscribe(Svmm.PubSub, "agents")

    event = %Event{
      kind: :heartbeat,
      agent_id: "test-agent-ingress",
      payload: %{hostname: "test-host"},
      received_at: DateTime.utc_now()
    }

    assert Ingress.handle(event) == :ok

    assert_receive %Event{
      kind: :heartbeat,
      agent_id: "test-agent-ingress",
      payload: %{hostname: "test-host"}
    }

    agent = Registry.get_agent("test-agent-ingress")
    assert agent != nil
    assert agent.status == :online
  end

  describe "inventory ingestion" do
    setup do
      on_exit(fn ->
        for prefix <- ["topology/hosts/", "topology/connections/", "topology/vms/"],
            {key, _v, _vsn} <- Enum.to_list(EKV.scan(:svmm_cluster, prefix)),
            String.contains?(key, "ingress") do
          EKV.delete(:svmm_cluster, key)
        end
      end)
    end

    defp ev(kind, payload),
      do: %Event{
        kind: kind,
        agent_id: "ingress-agent",
        payload: payload,
        received_at: DateTime.utc_now()
      }

    test "registration, vm and sync events populate the inventory" do
      reg = %{connection_type: :system, host: %{uuid: "ingress-host", hostname: "h"}}
      assert :ok = Ingress.handle(ev(:registration, reg))

      assert :ok =
               Ingress.handle(
                 ev(:vm, %{change: :added, uuid: "ingress-v1", name: "a", xml: "<d/>"})
               )

      assert :ok =
               Ingress.handle(
                 ev(:vm, %{change: :added, uuid: "ingress-v2", name: "b", xml: "<d/>"})
               )

      assert Svmm.Topology.get_vm("ingress-agent", "ingress-v1")

      assert :ok = Ingress.handle(ev(:vm_sync_complete, %{vm_uuids: ["ingress-v1"]}))
      assert Svmm.Topology.get_vm("ingress-agent", "ingress-v1")
      refute Svmm.Topology.get_vm("ingress-agent", "ingress-v2")

      # Large payloads stay out of the in-memory registry.
      assert Registry.get_agent("ingress-agent").metadata
             |> Map.keys()
             |> Enum.all?(&(&1 in [:agent_version, :connection_type, :user]))
    end

    test "malformed registration and vm events do not crash" do
      assert :ok = Ingress.handle(ev(:registration, %{hostname: "old-shape"}))
      assert :ok = Ingress.handle(ev(:vm, %{uuid: ""}))
    end
  end

  describe "command results" do
    test "complete the pending command and are broadcast" do
      Phoenix.PubSub.subscribe(Svmm.PubSub, Svmm.Agents.Commands.topic())
      cmd = %Svmm.Agents.Command{id: "ingress-cmd", action: :ping, params: %{echo: ""}}
      :ok = Svmm.Agents.Commands.track(cmd, "ingress-agent")

      Ingress.handle(%Event{
        kind: :command_result,
        agent_id: "ingress-agent",
        payload: %{
          command_id: "ingress-cmd",
          status: :ok,
          error_code: nil,
          message: "",
          data: %{"echo" => "x"}
        },
        received_at: DateTime.utc_now()
      })

      assert %{status: :ok, result: %{data: %{"echo" => "x"}}} =
               Svmm.Agents.Commands.get("ingress-cmd")

      assert_receive {:command_updated, %{id: "ingress-cmd", status: :ok}}
    end

    test "results for unknown commands or from another agent are ignored" do
      cmd = %Svmm.Agents.Command{id: "ingress-cmd2", action: :ping, params: %{echo: ""}}
      :ok = Svmm.Agents.Commands.track(cmd, "ingress-agent")

      for {agent, id} <- [
            {"ingress-agent", "unknown"},
            {"someone-else", "ingress-cmd2"},
            {"ingress-agent", nil}
          ] do
        assert :ok =
                 Ingress.handle(%Event{
                   kind: :command_result,
                   agent_id: agent,
                   payload: %{
                     command_id: id,
                     status: :ok,
                     error_code: nil,
                     message: "",
                     data: %{}
                   },
                   received_at: DateTime.utc_now()
                 })
      end

      assert %{status: :pending} = Svmm.Agents.Commands.get("ingress-cmd2")
    end
  end
end
