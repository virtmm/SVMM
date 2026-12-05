defmodule Svmm.CapabilitiesTest do
  use ExUnit.Case, async: true

  alias Svmm.Capabilities

  defp caps(domain, version \\ "10.10.2"), do: %{libvirt_version: version, domain: domain}

  test "domain gates follow what the agent reported" do
    full =
      caps(%{
        uefi: true,
        tpm: true,
        spice: true,
        vnc: true,
        disk_snapshot: true,
        external_snapshot: true,
        disk_bus_types: ["virtio"]
      })

    for feature <- ~w(uefi tpm spice vnc snapshots external_snapshots add_disk)a do
      assert Capabilities.gate(full, feature) == :yes
    end

    bare = caps(%{uefi: false, tpm: false, spice: false, vnc: true, disk_bus_types: []})
    assert Capabilities.gate(bare, :uefi) == :no
    assert Capabilities.gate(bare, :tpm) == :no
    assert Capabilities.gate(bare, :snapshots) == :no
    assert Capabilities.gate(bare, :add_disk) == :no
    refute Capabilities.allowed?(bare, :uefi)
  end

  test "an agent that did not say leaves the domain gates unknown, and unknown is allowed" do
    for c <- [nil, %{}, %{libvirt_version: "10.0.0"}, caps(%{})] do
      assert Capabilities.gate(c, :uefi) == :unknown
      assert Capabilities.allowed?(c, :uefi)
    end
  end

  test "network boot is for system connections" do
    assert Capabilities.gate(%{}, :pxe, :system) == :yes
    assert Capabilities.gate(%{}, :pxe, :session) == :no
  end

  test "shared directories depend on the libvirt version and the connection" do
    assert Capabilities.gate(caps(nil, "6.8.0"), :shared_directories, :system) == :yes
    assert Capabilities.gate(caps(nil, "6.7.9"), :shared_directories, :system) == :no
    assert Capabilities.gate(caps(nil, "9.9.9"), :shared_directories, :session) == :no
    assert Capabilities.gate(caps(nil, "10.0.0"), :shared_directories, :session) == :yes
    assert Capabilities.gate(caps(nil, ""), :shared_directories, :system) == :unknown
  end

  describe "shared directories reported by the agent" do
    defp shared(domain, tools),
      do: %{libvirt_version: "10.10.2", available_tools: tools, domain: domain}

    test "need virtiofs, shared memory and virtiofsd" do
      ok = %{
        filesystem: true,
        filesystem_drivers: ["path", "virtiofs"],
        memory_backing_sources: ["memfd"]
      }

      assert Capabilities.gate(shared(ok, ["virtiofsd"]), :shared_directories) == :yes
      # The helper is missing.
      assert Capabilities.gate(shared(ok, ["qemu-img"]), :shared_directories) == :no
      # No virtiofs driver, or no shared memory source.
      assert Capabilities.gate(
               shared(%{ok | filesystem_drivers: ["path"]}, ["virtiofsd"]),
               :shared_directories
             ) == :no

      assert Capabilities.gate(
               shared(%{ok | memory_backing_sources: ["anonymous"]}, ["virtiofsd"]),
               :shared_directories
             ) == :no

      # The hypervisor said it cannot share at all, whatever the libvirt version.
      assert Capabilities.gate(
               shared(%{ok | filesystem: false}, ["virtiofsd"]),
               :shared_directories
             ) == :no
    end

    test "an agent that does not say falls back to the libvirt version" do
      assert Capabilities.gate(shared(%{filesystem: nil}, []), :shared_directories) == :yes
    end
  end

  test "versions parse" do
    assert Capabilities.parse_version("10.10.2") == {10, 10, 2}
    assert Capabilities.parse_version("9.1") == {9, 1, 0}
    assert Capabilities.parse_version("9") == {9, 0, 0}
    assert Capabilities.parse_version("x.y") == nil
    assert Capabilities.parse_version(nil) == nil
  end

  test "every gate has a reason" do
    for feature <- Capabilities.features(), do: assert(is_binary(Capabilities.reason(feature)))
  end
end
