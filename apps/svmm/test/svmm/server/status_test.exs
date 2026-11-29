defmodule Svmm.Server.StatusTest do
  use ExUnit.Case, async: true

  alias Svmm.Server.Status

  test "snapshot reports this node, counts and health" do
    snap = Status.snapshot()

    assert [%{self?: true, role: :primary} | _] = snap.nodes
    assert snap.primaries >= 1
    assert snap.replicas == 0
    assert snap.connected_agents == 0
    assert is_integer(snap.registered_agents)
    assert snap.ekv_up?
    refute snap.grpc_listening?
    assert snap.uptime_seconds >= 0
    assert snap.version =~ ~r/^\d/
  end

  test "role is derived from the node name" do
    assert Status.role_from_name("replica@10.0.0.2") == :replica
    assert Status.role_from_name("primary@10.0.0.1") == :primary
    assert Status.role_from_name("other@host") == :primary
  end

  test "host part of a node name" do
    assert Status.host_part("primary@10.0.0.1") == "10.0.0.1"
    assert Status.host_part("nonode") == nil
  end

  test "reports the gRPC listener as up when something listens on the configured port" do
    {:ok, socket} = :gen_tcp.listen(0, [:binary, active: false])
    {:ok, port} = :inet.port(socket)
    prev = Application.get_env(:svmm, :grpc_enabled)
    Application.put_env(:svmm, :grpc_enabled, true)
    Application.put_env(:svmm, :grpc_port, port)

    on_exit(fn ->
      :gen_tcp.close(socket)
      Application.put_env(:svmm, :grpc_enabled, prev)
      Application.delete_env(:svmm, :grpc_port)
    end)

    assert Status.snapshot().grpc_listening?
  end

  test "the first node is this one and has an address when the host has a network interface" do
    [own | _] = Status.nodes()
    assert own.self?
    assert own.ip == nil or own.ip =~ ~r/^\d+\.\d+\.\d+\.\d+$/
  end
end
