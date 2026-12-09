defmodule Svmm.Grpc.PayloadTest do
  use ExUnit.Case, async: true

  alias Svmm.Agent.V1.{
    Heartbeat,
    DomainCapabilities,
    HostCapabilities,
    HostHardware,
    HostResources,
    VmAddresses,
    NetworkInterface,
    OperatingSystem,
    Registration,
    Vm,
    VmSyncComplete
  }

  alias Svmm.Grpc.Payload

  test "registration maps enums, hardware and nics" do
    reg = %Registration{
      connection_type: :CONNECTION_TYPE_SESSION,
      user: "alice",
      agent_version: "1",
      host: %HostHardware{
        uuid: "u",
        cpu_generation: "Cascadelake-Server",
        os: %OperatingSystem{
          name: "linux",
          version: "F42",
          kernel: "6",
          id: "fedora",
          version_id: "42"
        },
        nics: [%NetworkInterface{name: "eno1", link_up: true, addresses: ["10.0.0.1/24"]}]
      }
    }

    assert %{
             connection_type: :session,
             user: "alice",
             host: %{
               uuid: "u",
               cpu_generation: "Cascadelake-Server",
               os: %{name: "linux", kernel: "6", id: "fedora", version_id: "42"},
               nics: [%{name: "eno1", link_up: true, addresses: ["10.0.0.1/24"]}]
             }
           } = Payload.from_proto(:registration, reg)
  end

  test "vm_addresses and the host devices and interfaces are mapped" do
    addr = %VmAddresses{
      vms: [
        %VmAddresses.Vm{
          vm_uuid: "u",
          interfaces: [
            %VmAddresses.Interface{
              name: "eth0",
              mac: "52:54:00:00:00:01",
              addresses: [
                %VmAddresses.Address{ip: "10.0.0.5", prefix: 24, family: "ipv4", source: "lease"}
              ]
            }
          ]
        }
      ]
    }

    assert %{
             vms: [
               %{
                 vm_uuid: "u",
                 interfaces: [
                   %{mac: "52:54:00:00:00:01", addresses: [%{ip: "10.0.0.5", source: "lease"}]}
                 ]
               }
             ]
           } = Payload.from_proto(:vm_addresses, addr)

    res = %HostResources{
      devices: [
        %HostResources.NodeDevice{address: "0000:01:00.0", iommu_group: 14, driver: "vfio-pci"}
      ],
      interfaces: [
        %HostResources.HostInterface{name: "br0", kind: "bridge", addresses: ["10.0.0.2/24"]}
      ]
    }

    assert %{
             devices: [%{address: "0000:01:00.0", iommu_group: 14, driver: "vfio-pci"}],
             interfaces: [%{name: "br0", kind: "bridge", addresses: ["10.0.0.2/24"]}]
           } = Payload.from_proto(:host_resources, res)
  end

  test "disk and shared directory capabilities are mapped, an unsaid answer stays nil" do
    caps = fn filesystem ->
      %HostCapabilities{
        image_formats: ["raw", "qcow2"],
        domain: %DomainCapabilities{
          disk_devices: ["disk", "lun"],
          disk_models: ["virtio"],
          filesystem: filesystem,
          filesystem_drivers: ["virtiofs"],
          memory_backing_sources: ["memfd"]
        }
      }
    end

    reg = fn fs -> %Registration{host: %HostHardware{uuid: "u"}, capabilities: caps.(fs)} end

    assert %{
             host: %{
               capabilities: %{
                 image_formats: ["raw", "qcow2"],
                 domain: %{
                   disk_devices: ["disk", "lun"],
                   disk_models: ["virtio"],
                   filesystem: true,
                   filesystem_drivers: ["virtiofs"],
                   memory_backing_sources: ["memfd"]
                 }
               }
             }
           } = Payload.from_proto(:registration, reg.(true))

    assert %{host: %{capabilities: %{domain: %{filesystem: false}}}} =
             Payload.from_proto(:registration, reg.(false))

    assert %{host: %{capabilities: %{domain: %{filesystem: nil}}}} =
             Payload.from_proto(:registration, reg.(nil))
  end

  test "registration carries the host capabilities inside the host" do
    reg = %Registration{
      host: %HostHardware{uuid: "u"},
      capabilities: %HostCapabilities{
        libvirt_version: "10.10.2",
        hypervisor_type: "QEMU",
        hypervisor_version: "9.1.0",
        hardware_virtualization: true,
        max_vcpus: 512,
        guest_architectures: ["x86_64"],
        available_tools: ["qemu-img"],
        tuned_profile: "virtual-host"
      }
    }

    assert %{
             host: %{
               capabilities: %{
                 libvirt_version: "10.10.2",
                 hypervisor_type: "QEMU",
                 hypervisor_version: "9.1.0",
                 hardware_virtualization: true,
                 max_vcpus: 512,
                 guest_architectures: ["x86_64"],
                 available_tools: ["qemu-img"],
                 tuned_profile: "virtual-host"
               }
             }
           } = Payload.from_proto(:registration, reg)

    # An older agent sends none.
    assert %{host: %{capabilities: %{}}} =
             Payload.from_proto(:registration, %Registration{host: %HostHardware{uuid: "u"}})
  end

  test "libvirt status is mapped; an agent without libvirt has no host and an unknown type" do
    down = %Registration{libvirt_status: :LIBVIRT_STATUS_UNAVAILABLE, libvirt_error: "no socket"}

    assert %{
             connection_type: :unknown,
             libvirt_status: :unavailable,
             libvirt_error: "no socket",
             host: nil
           } = Payload.from_proto(:registration, down)

    ok = %Registration{libvirt_status: :LIBVIRT_STATUS_OK, host: %HostHardware{uuid: "u"}}

    assert %{libvirt_status: :ok, connection_type: :system} =
             Payload.from_proto(:registration, ok)
  end

  test "agents that predate the libvirt status: a host means libvirt works" do
    assert %{libvirt_status: :ok} =
             Payload.from_proto(:registration, %Registration{host: %HostHardware{uuid: "u"}})

    assert %{libvirt_status: :unavailable, host: nil} =
             Payload.from_proto(:registration, %Registration{})

    assert %{os: %{}} =
             Payload.from_proto(:registration, %Registration{host: %HostHardware{uuid: "u"}}).host
  end

  test "vm maps change, state and observed_at" do
    vm = %Vm{
      change: :CHANGE_REMOVED,
      uuid: "v",
      state: :STATE_PMSUSPENDED,
      observed_at: %Google.Protobuf.Timestamp{seconds: 1_700_000_000, nanos: 5000}
    }

    assert %{change: :removed, state: :pmsuspended, observed_at: %DateTime{} = at} =
             Payload.from_proto(:vm, vm)

    assert DateTime.to_unix(at) == 1_700_000_000

    assert %{change: :modified, state: :unknown, observed_at: nil} =
             Payload.from_proto(:vm, %Vm{})
  end

  test "all vm states" do
    for {proto, atom} <- [
          STATE_RUNNING: :running,
          STATE_BLOCKED: :blocked,
          STATE_PAUSED: :paused,
          STATE_SHUTDOWN: :shutdown,
          STATE_SHUTOFF: :shutoff,
          STATE_CRASHED: :crashed
        ] do
      assert %{state: ^atom} = Payload.from_proto(:vm, %Vm{state: proto})
    end

    assert %{change: :added} = Payload.from_proto(:vm, %Vm{change: :CHANGE_ADDED})
  end

  test "heartbeat and sync complete" do
    assert %{agent_version: "1"} = Payload.from_proto(:heartbeat, %Heartbeat{agent_version: "1"})

    assert %{vm_uuids: ["a"]} =
             Payload.from_proto(:vm_sync_complete, %VmSyncComplete{vm_uuids: ["a"]})
  end

  test "command progress keeps an unknown percent apart from 0" do
    alias Svmm.Agent.V1.CommandProgress

    assert %{
             step: "copying",
             message: "m",
             percent: 0,
             bytes_done: 1,
             bytes_total: 2,
             step_index: 1,
             step_count: 3
           } =
             Payload.from_proto(:command_progress, %CommandProgress{
               step: "copying",
               message: "m",
               percent: 0,
               bytes_done: 1,
               bytes_total: 2,
               step_index: 1,
               step_count: 3
             })

    assert %{percent: nil} =
             Payload.from_proto(:command_progress, %CommandProgress{step: "waiting"})
  end

  test "command result maps status and error codes" do
    alias Svmm.Agent.V1.CommandResult

    assert %{status: :ok, error_code: nil, data: %{"echo" => "x"}} =
             Payload.from_proto(:command_result, %CommandResult{
               status: :STATUS_OK,
               data: %{"echo" => "x"}
             })

    for {proto, atom} <- [
          ERROR_CODE_NOT_FOUND: :not_found,
          ERROR_CODE_INVALID_PARAMS: :invalid_params,
          ERROR_CODE_HYPERVISOR_ERROR: :hypervisor_error,
          ERROR_CODE_UNSUPPORTED: :unsupported,
          ERROR_CODE_TIMEOUT: :timeout,
          ERROR_CODE_INTERNAL: :internal,
          ERROR_CODE_INVALID_STATE: :invalid_state,
          ERROR_CODE_ALREADY_EXISTS: :already_exists,
          ERROR_CODE_IN_USE: :in_use,
          ERROR_CODE_BUSY: :busy,
          ERROR_CODE_NO_SPACE: :no_space,
          ERROR_CODE_PERMISSION_DENIED: :permission_denied,
          ERROR_CODE_CANCELLED: :cancelled
        ] do
      assert %{status: :error, error_code: ^atom, message: "m"} =
               Payload.from_proto(:command_result, %CommandResult{
                 status: :STATUS_ERROR,
                 error_code: proto,
                 message: "m"
               })
    end

    assert %{status: :error, error_code: nil} =
             Payload.from_proto(:command_result, %CommandResult{})
  end
end
