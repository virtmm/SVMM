defmodule Svmm.Grpc.UsagePayloadTest do
  use ExUnit.Case, async: true

  alias Svmm.Agent.V1.{DomainCapabilities, HostCapabilities, HostHardware, Registration, VmUsage}
  alias Svmm.Grpc.Payload

  test "usage samples keep counters and turn an unknown memory use into nil" do
    usage = %VmUsage{
      samples: [
        %VmUsage.Sample{
          vm_uuid: "a",
          observed_at: %Google.Protobuf.Timestamp{seconds: 1_700_000_000, nanos: 500_000_000},
          vcpus: 2,
          cpu_time_ns: 123,
          memory_total_bytes: 1000,
          memory_used_bytes: 400,
          memory_used_known: true
        },
        %VmUsage.Sample{vm_uuid: "b", memory_total_bytes: 1000, memory_used_bytes: 0}
      ]
    }

    assert %{samples: [a, b]} = Payload.from_proto(:vm_usage, usage)

    assert %{vm_uuid: "a", vcpus: 2, cpu_time_ns: 123, memory_used_bytes: 400} = a
    assert a.observed_at == ~U[2023-11-14 22:13:20.500000Z]
    assert b.memory_used_bytes == nil
    assert b.observed_at == nil
  end

  test "registration carries the domain capabilities, or none" do
    domain = %DomainCapabilities{
      arch: "aarch64",
      machine: "virt",
      max_vcpus: 512,
      uefi: true,
      disk_bus_types: ["virtio", "scsi"],
      tpm: false,
      external_snapshot: true
    }

    reg = %Registration{
      host: %HostHardware{uuid: "u"},
      capabilities: %HostCapabilities{libvirt_version: "10.0.0", domain: domain}
    }

    assert %{host: %{capabilities: %{libvirt_version: "10.0.0", domain: d}}} =
             Payload.from_proto(:registration, reg)

    assert %{arch: "aarch64", machine: "virt", max_vcpus: 512, uefi: true, tpm: false} = d
    assert d.disk_bus_types == ["virtio", "scsi"] and d.external_snapshot

    # An agent that could not say leaves the key out, which the gates read as unknown.
    bare = %Registration{host: %HostHardware{uuid: "u"}, capabilities: %HostCapabilities{}}
    assert %{host: %{capabilities: caps}} = Payload.from_proto(:registration, bare)
    refute Map.has_key?(caps, :domain)
  end
end
