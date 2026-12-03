defmodule Svmm.Grpc.CommandEncoderTest do
  use ExUnit.Case, async: true

  alias Svmm.Agents.Command
  alias Svmm.Grpc.CommandEncoder
  alias SvmmProto.Events

  defp encode(action, params),
    do: CommandEncoder.to_cloud_event(%Command{id: "c1", action: action, params: params})

  test "ping" do
    assert {:ok, ev} = encode(:ping, %{echo: "hi"})
    assert ev.id == "c1"
    assert ev.source == "svmm-server"
    assert {:ok, %{echo: "hi"}} = Events.parse_ping(ev)
  end

  test "start_vm and stop_vm" do
    assert {:ok, ev} = encode(:start_vm, %{vm_uuid: "u"})
    assert {:ok, %{vm_uuid: "u"}} = Events.parse_start_vm(ev)

    assert {:ok, ev} = encode(:stop_vm, %{vm_uuid: "u", force: true})
    assert {:ok, %{vm_uuid: "u", force: true}} = Events.parse_stop_vm(ev)

    assert {:ok, ev} = encode(:stop_vm, %{vm_uuid: "u"})
    assert {:ok, %{force: false}} = Events.parse_stop_vm(ev)
  end

  test "reboot_vm, pause_vm and resume_vm" do
    assert {:ok, ev} = encode(:reboot_vm, %{vm_uuid: "u"})
    assert {:ok, %{vm_uuid: "u"}} = Events.parse_reboot_vm(ev)

    assert {:ok, ev} = encode(:pause_vm, %{vm_uuid: "u"})
    assert {:ok, %{vm_uuid: "u"}} = Events.parse_pause_vm(ev)

    assert {:ok, ev} = encode(:resume_vm, %{vm_uuid: "u"})
    assert {:ok, %{vm_uuid: "u"}} = Events.parse_resume_vm(ev)
  end

  test "open_console carries the VM and the session key" do
    assert {:ok, ev} = encode(:open_console, %{vm_uuid: "u", session_key: "secret"})

    assert {:ok, %{vm_uuid: "u", session_key: "secret", kind: :KIND_VNC}} =
             Events.parse_open_console(ev)
  end

  test "full_refresh" do
    assert {:ok, ev} = encode(:full_refresh, %{})
    assert {:ok, _} = Events.parse_full_refresh(ev)
  end

  test "unsupported actions and malformed params" do
    assert {:error, :unsupported_action} = encode(:reboot, %{})
    assert {:error, :unsupported_action} = encode(:start_vm, %{})
  end
end
