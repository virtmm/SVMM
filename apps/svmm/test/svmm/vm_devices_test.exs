defmodule Svmm.VmDevicesTest do
  use ExUnit.Case, async: true

  alias Svmm.VmDevices

  @xml """
  <domain type='kvm'>
    <name>web</name>
    <devices>
      <disk type='file' device='disk'>
        <driver name='qemu' type='qcow2'/>
        <source file='/var/lib/libvirt/images/web.qcow2'/>
        <target dev='vda' bus='virtio'/>
      </disk>
      <disk type='file' device='cdrom'>
        <driver name='qemu' type='raw'/>
        <source file='/isos/fedora.iso'/>
        <target dev='sda' bus='sata'/>
        <readonly/>
      </disk>
      <disk type='volume' device='disk'>
        <source pool='default' volume='data.img'/>
        <target dev='vdb' bus='virtio'/>
      </disk>
      <disk type='network' device='disk'>
        <source protocol='rbd' name='pool/img'/>
        <target dev='vdc' bus='virtio'/>
      </disk>
      <disk type='block' device='disk'><source dev='/dev/sdb'/><target dev='vdd'/></disk>
      <interface type='network'>
        <mac address='52:54:00:aa:bb:cc'/>
        <source network='default'/>
        <model type='virtio'/>
        <target dev='vnet3'/>
      </interface>
      <interface type='bridge'><mac address='52:54:00:00:00:01'/><source bridge='br0'/></interface>
      <interface type='user'><mac address='52:54:00:00:00:02'/></interface>
    </devices>
  </domain>
  """

  test "reads the disks" do
    assert {:ok, %{disks: [vda, cdrom, volume, rbd, block]}} = VmDevices.parse(@xml)

    assert vda == %{
             device: "disk",
             target: "vda",
             bus: "virtio",
             format: "qcow2",
             source: "/var/lib/libvirt/images/web.qcow2",
             readonly?: false
           }

    assert %{device: "cdrom", bus: "sata", source: "/isos/fedora.iso", readonly?: true} = cdrom
    assert %{source: "default/data.img", format: ""} = volume
    assert %{source: "rbd://pool/img"} = rbd
    assert %{source: "/dev/sdb", bus: ""} = block
  end

  test "reads the interfaces" do
    assert {:ok, %{interfaces: [net, bridge, user]}} = VmDevices.parse(@xml)

    assert net == %{
             type: "network",
             mac: "52:54:00:aa:bb:cc",
             model: "virtio",
             source: "default",
             target: "vnet3"
           }

    assert %{type: "bridge", source: "br0", model: ""} = bridge
    assert %{type: "user", source: ""} = user
  end

  test "a domain without devices has none" do
    assert {:ok, %{disks: [], interfaces: []}} = VmDevices.parse("<domain/>")
  end

  test "bad input is an error, not a crash" do
    for bad <- ["", "<domain><devices>", "not xml", nil, 5] do
      assert {:error, :invalid_xml} = VmDevices.parse(bad)
    end
  end

  test "documents with a DTD or entities are refused" do
    bomb = ~s(<?xml version="1.0"?><!DOCTYPE d [<!ENTITY a "aaaa">]><domain>&a;</domain>)
    assert {:error, :invalid_xml} = VmDevices.parse(bomb)
  end
end
