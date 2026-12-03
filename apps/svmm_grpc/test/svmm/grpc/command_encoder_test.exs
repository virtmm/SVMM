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

  test "open_console asks for the serial console when told to" do
    assert {:ok, ev} = encode(:open_console, %{vm_uuid: "u", session_key: "s", kind: :serial})
    assert {:ok, %{kind: :KIND_SERIAL, vm_uuid: "u"}} = Events.parse_open_console(ev)
  end

  test "full_refresh" do
    assert {:ok, ev} = encode(:full_refresh, %{})
    assert {:ok, _} = Events.parse_full_refresh(ev)
  end

  test "unsupported actions and malformed params" do
    assert {:error, :unsupported_action} = encode(:reboot, %{})
    assert {:error, :unsupported_action} = encode(:start_vm, %{})
  end

  test "define_vm and create_vm" do
    assert {:ok, ev} = encode(:define_vm, %{xml: "<domain/>", start: true})
    assert {:ok, %{xml: "<domain/>", start: true}} = Events.parse_define_vm(ev)

    {:ok, spec} =
      Svmm.Agents.VmSpec.normalize(%{
        name: "web",
        memory_bytes: 1_073_741_824,
        vcpus: 2,
        firmware: :uefi,
        source_kind: :iso,
        source_path: "/a.iso",
        network: "br0"
      })

    assert {:ok, ev} = encode(:create_vm, %{spec: spec, start: false})
    assert {:ok, %{start: false, spec: wire}} = Events.parse_create_vm(ev)
    assert wire.name == "web" and wire.vcpus == 2 and wire.network == "br0"
    assert wire.firmware == :FIRMWARE_UEFI

    assert wire.disk.kind == :KIND_NEW_QCOW2 and
             wire.disk.size_bytes == Svmm.Agents.VmSpec.default_disk_size()

    assert wire.source.kind == :KIND_ISO and wire.source.path == "/a.iso"
    assert wire.vnc and wire.serial
  end
end
