defmodule Svmm.Grpc.CommandEncoder do
  @moduledoc """
  Turns a `Svmm.Agents.Command` into the CloudEvent sent on the agent's stream.

  The command id becomes the CloudEvent id; the agent answers with it as the
  result's `correlationid`.
  """

  alias Io.Cloudevents.V1.CloudEvent
  alias Svmm.Agent.V1.{CreateNetworkCommand, VmSpec}
  alias Svmm.Agents.Command
  alias SvmmProto.Events

  @spec to_cloud_event(Command.t()) :: {:ok, CloudEvent.t()} | {:error, :unsupported_action}
  def to_cloud_event(%Command{id: id, action: :ping, params: params}),
    do: {:ok, Events.new_ping(id, Map.get(params, :echo, ""))}

  def to_cloud_event(%Command{id: id, action: :start_vm, params: %{vm_uuid: uuid}}),
    do: {:ok, Events.new_start_vm(id, uuid)}

  def to_cloud_event(%Command{id: id, action: :stop_vm, params: %{vm_uuid: uuid} = params}),
    do: {:ok, Events.new_stop_vm(id, uuid, Map.get(params, :force, false))}

  def to_cloud_event(%Command{id: id, action: :delete_vm, params: %{vm_uuid: uuid} = params}),
    do:
      {:ok,
       Events.new_delete_vm(
         id,
         uuid,
         Map.get(params, :remove_storage, false),
         Map.get(params, :remove_paths, [])
       )}

  def to_cloud_event(%Command{id: id, action: :list_volumes, params: %{pool: pool}}),
    do: {:ok, Events.new_list_volumes(id, pool)}

  def to_cloud_event(%Command{id: id, action: :delete_volume, params: %{pool: pool, name: name}}),
    do: {:ok, Events.new_delete_volume(id, pool, name)}

  def to_cloud_event(%Command{
        id: id,
        action: :change_media,
        params: %{vm_uuid: uuid, target: target, path: path}
      }),
      do: {:ok, Events.new_change_media(id, uuid, target, path)}

  def to_cloud_event(%Command{id: id, action: :reboot_vm, params: %{vm_uuid: uuid}}),
    do: {:ok, Events.new_reboot_vm(id, uuid)}

  def to_cloud_event(%Command{id: id, action: :pause_vm, params: %{vm_uuid: uuid}}),
    do: {:ok, Events.new_pause_vm(id, uuid)}

  def to_cloud_event(%Command{id: id, action: :resume_vm, params: %{vm_uuid: uuid}}),
    do: {:ok, Events.new_resume_vm(id, uuid)}

  def to_cloud_event(%Command{
        id: id,
        action: :open_console,
        params: %{vm_uuid: uuid, session_key: key} = params
      }),
      do: {:ok, Events.new_open_console(id, uuid, key, Map.get(params, :kind, :vnc))}

  def to_cloud_event(%Command{id: id, action: :define_vm, params: %{xml: xml} = params}),
    do: {:ok, Events.new_define_vm(id, xml, Map.get(params, :start, false))}

  def to_cloud_event(%Command{id: id, action: :create_vm, params: %{spec: spec} = params}),
    do: {:ok, Events.new_create_vm(id, to_proto_spec(spec), Map.get(params, :start, false))}

  def to_cloud_event(%Command{id: id, action: :create_network, params: params}) do
    cmd = %CreateNetworkCommand{
      name: params.name,
      mode: network_mode(params.mode),
      bridge: params.bridge,
      address: params.address,
      dhcp: params.dhcp,
      autostart: params.autostart,
      start: params.start
    }

    {:ok, Events.new_create_network(id, cmd)}
  end

  def to_cloud_event(%Command{id: id, action: :network_action, params: %{name: name, op: op}}),
    do: {:ok, Events.new_network_action(id, name, network_op(op))}

  def to_cloud_event(%Command{id: id, action: :full_refresh}),
    do: {:ok, Events.new_full_refresh(id)}

  def to_cloud_event(%Command{}), do: {:error, :unsupported_action}

  # A normalized `Svmm.Agents.VmSpec` map to the wire message.
  defp to_proto_spec(spec) do
    %VmSpec{
      name: spec.name,
      memory_bytes: spec.memory_bytes,
      vcpus: spec.vcpus,
      os_variant: spec.os_variant,
      firmware: firmware(spec.firmware),
      disk: %VmSpec.Disk{
        kind: disk_kind(spec.disk.kind),
        size_bytes: spec.disk.size_bytes,
        pool: spec.disk.pool,
        path: spec.disk.path
      },
      source: %VmSpec.InstallSource{kind: source_kind(spec.source.kind), path: spec.source.path},
      network: spec.network,
      vnc: spec.vnc,
      serial: spec.serial
    }
  end

  defp network_mode(:nat), do: :MODE_NAT
  defp network_mode(:isolated), do: :MODE_ISOLATED
  defp network_mode(:bridge), do: :MODE_BRIDGE

  defp network_op(:start), do: :ACTION_START
  defp network_op(:stop), do: :ACTION_STOP
  defp network_op(:delete), do: :ACTION_DELETE
  defp network_op(:autostart_on), do: :ACTION_AUTOSTART_ON
  defp network_op(:autostart_off), do: :ACTION_AUTOSTART_OFF

  defp firmware(:uefi), do: :FIRMWARE_UEFI
  defp firmware(_bios), do: :FIRMWARE_BIOS

  defp disk_kind(:new_qcow2), do: :KIND_NEW_QCOW2
  defp disk_kind(:new_raw), do: :KIND_NEW_RAW
  defp disk_kind(:existing), do: :KIND_EXISTING
  defp disk_kind(:none), do: :KIND_NONE

  defp source_kind(:iso), do: :KIND_ISO
  defp source_kind(:pxe), do: :KIND_PXE
  defp source_kind(:none), do: :KIND_NONE
end
