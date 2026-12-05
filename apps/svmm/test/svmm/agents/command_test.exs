defmodule Svmm.Agents.CommandTest do
  use ExUnit.Case, async: true

  alias Svmm.Agents.Command

  test "lists the supported actions" do
    assert Command.actions() == [
             :ping,
             :start_vm,
             :stop_vm,
             :delete_vm,
             :list_volumes,
             :delete_volume,
             :change_media,
             :reboot_vm,
             :pause_vm,
             :resume_vm,
             :open_console,
             :define_vm,
             :create_vm,
             :create_network,
             :network_action,
             :full_refresh
           ]
  end

  test "ping defaults to an empty echo" do
    assert {:ok, %Command{id: "c1", action: :ping, params: %{echo: ""}}} =
             Command.build("c1", :ping, %{})

    assert {:ok, %{params: %{echo: "hi"}}} = Command.build("c1", :ping, %{echo: "hi"})
    assert {:error, :invalid_params} = Command.build("c1", :ping, %{echo: 5})
  end

  test "start_vm requires a vm_uuid" do
    assert {:ok, %{params: %{vm_uuid: "u"}}} =
             Command.build("c1", :start_vm, %{vm_uuid: "u", extra: 1})

    assert {:error, :invalid_params} = Command.build("c1", :start_vm, %{})
    assert {:error, :invalid_params} = Command.build("c1", :start_vm, %{vm_uuid: ""})
    assert {:error, :invalid_params} = Command.build("c1", :start_vm, %{vm_uuid: 1})
  end

  test "delete_vm requires a vm_uuid and a boolean remove_storage" do
    assert {:ok, %{params: %{vm_uuid: "u", remove_storage: false}}} =
             Command.build("c1", :delete_vm, %{vm_uuid: "u"})

    assert {:ok, %{params: %{remove_storage: true}}} =
             Command.build("c1", :delete_vm, %{vm_uuid: "u", remove_storage: true})

    assert {:error, :invalid_params} =
             Command.build("c1", :delete_vm, %{vm_uuid: "u", remove_storage: "yes"})

    assert {:error, :invalid_params} = Command.build("c1", :delete_vm, %{remove_storage: true})

    assert {:ok, %{params: %{remove_paths: ["/i/a.qcow2"]}}} =
             Command.build("c1", :delete_vm, %{vm_uuid: "u", remove_paths: ["/i/a.qcow2"]})

    for bad <- [["relative"], [""], [1], "x", ["/a\nb"]] do
      assert {:error, :invalid_params} =
               Command.build("c1", :delete_vm, %{vm_uuid: "u", remove_paths: bad})
    end
  end

  test "volume and media commands validate their names and paths" do
    assert {:ok, %{params: %{pool: "images"}}} =
             Command.build("c", :list_volumes, %{pool: "images"})

    assert {:error, :invalid_params} = Command.build("c", :list_volumes, %{pool: ""})
    assert {:error, :invalid_params} = Command.build("c", :list_volumes, %{pool: "a/b"})

    assert {:ok, %{params: %{pool: "p", name: "a.qcow2"}}} =
             Command.build("c", :delete_volume, %{pool: "p", name: "a.qcow2"})

    assert {:error, :invalid_params} =
             Command.build("c", :delete_volume, %{pool: "p", name: "../x"})

    assert {:error, :invalid_params} = Command.build("c", :delete_volume, %{pool: "p"})

    assert {:ok, %{params: %{vm_uuid: "u", target: "sda", path: "/i/a.iso"}}} =
             Command.build("c", :change_media, %{vm_uuid: "u", target: "sda", path: "/i/a.iso"})

    assert {:ok, %{params: %{path: ""}}} =
             Command.build("c", :change_media, %{vm_uuid: "u", target: "sda"})

    for bad <- ["relative.iso", "/a\nb", 5] do
      assert {:error, :invalid_params} =
               Command.build("c", :change_media, %{vm_uuid: "u", target: "sda", path: bad})
    end

    assert {:error, :invalid_params} = Command.build("c", :change_media, %{vm_uuid: "u"})
  end

  test "stop_vm requires a vm_uuid and a boolean force" do
    assert {:ok, %{params: %{vm_uuid: "u", force: false}}} =
             Command.build("c1", :stop_vm, %{vm_uuid: "u"})

    assert {:ok, %{params: %{force: true}}} =
             Command.build("c1", :stop_vm, %{vm_uuid: "u", force: true})

    assert {:error, :invalid_params} =
             Command.build("c1", :stop_vm, %{vm_uuid: "u", force: "yes"})

    assert {:error, :invalid_params} = Command.build("c1", :stop_vm, %{force: true})
  end

  test "reboot_vm, pause_vm and resume_vm require a vm_uuid" do
    for action <- [:reboot_vm, :pause_vm, :resume_vm] do
      assert {:ok, %{action: ^action, params: %{vm_uuid: "u"}}} =
               Command.build("c1", action, %{vm_uuid: "u", ignored: 1})

      assert {:error, :invalid_params} = Command.build("c1", action, %{})
      assert {:error, :invalid_params} = Command.build("c1", action, %{vm_uuid: ""})
    end
  end

  test "open_console needs a vm_uuid and a session_key" do
    assert {:ok, %{params: %{vm_uuid: "u", session_key: "k"}}} =
             Command.build("c1", :open_console, %{vm_uuid: "u", session_key: "k", extra: 1})

    assert {:error, :invalid_params} = Command.build("c1", :open_console, %{vm_uuid: "u"})

    assert {:error, :invalid_params} =
             Command.build("c1", :open_console, %{vm_uuid: "u", session_key: ""})

    assert {:error, :invalid_params} = Command.build("c1", :open_console, %{session_key: "k"})
  end

  test "open_console takes a kind, vnc by default" do
    assert {:ok, %{params: %{kind: :vnc}}} =
             Command.build("c1", :open_console, %{vm_uuid: "u", session_key: "k"})

    assert {:ok, %{params: %{kind: :serial}}} =
             Command.build("c1", :open_console, %{vm_uuid: "u", session_key: "k", kind: :serial})

    assert {:error, :invalid_params} =
             Command.build("c1", :open_console, %{vm_uuid: "u", session_key: "k", kind: :rdp})
  end

  test "full_refresh takes no params" do
    assert {:ok, %{params: %{}}} = Command.build("c1", :full_refresh, %{anything: 1})
  end

  test "unknown actions and bad arguments" do
    assert {:error, :unknown_action} = Command.build("c1", :reboot, %{})
    assert {:error, :unknown_action} = Command.build("c1", "start_vm", %{})
    assert {:error, :invalid_params} = Command.build("c1", :ping, "not a map")
    assert {:error, :invalid_params} = Command.build(nil, :ping, %{})
  end

  describe "virtual networks" do
    test "create_network is normalized, booleans default to false" do
      assert {:ok,
              %{
                params: %{
                  name: "lab",
                  mode: :nat,
                  bridge: "",
                  address: "192.168.150.1/24",
                  dhcp: false,
                  autostart: false,
                  start: false
                }
              }} =
               Command.build("c", :create_network, %{
                 name: "lab",
                 mode: :nat,
                 address: "192.168.150.1/24"
               })

      assert {:ok, %{params: %{mode: :bridge, bridge: "br0", start: true}}} =
               Command.build("c", :create_network, %{
                 name: "lan",
                 mode: :bridge,
                 bridge: "br0",
                 start: true
               })
    end

    test "create_network refuses what the agent would" do
      for bad <- [
            %{mode: :nat},
            %{name: "", mode: :nat},
            %{name: "a b", mode: :nat},
            %{name: "../x", mode: :nat},
            %{name: "lab"},
            %{name: "lab", mode: :weird},
            %{name: "lab", mode: "nat"},
            %{name: "lab", mode: :nat, address: 5},
            %{name: "lab", mode: :nat, bridge: 5},
            %{name: "lab", mode: :nat, dhcp: "yes"}
          ] do
        assert {:error, :invalid_params} = Command.build("c", :create_network, bad), inspect(bad)
      end
    end

    test "network_action needs a name and a known op" do
      for op <- [:start, :stop, :delete, :autostart_on, :autostart_off] do
        assert {:ok, %{params: %{name: "lab", op: ^op}}} =
                 Command.build("c", :network_action, %{name: "lab", op: op})
      end

      for bad <- [
            %{op: :start},
            %{name: "lab"},
            %{name: "lab", op: :explode},
            %{name: 1, op: :stop}
          ] do
        assert {:error, :invalid_params} = Command.build("c", :network_action, bad), inspect(bad)
      end
    end
  end

  describe "define_vm and create_vm" do
    test "define_vm needs xml within the limit" do
      assert {:ok, %{params: %{xml: "<domain/>", start: false}}} =
               Command.build("c", :define_vm, %{xml: "<domain/>"})

      assert {:ok, %{params: %{start: true}}} =
               Command.build("c", :define_vm, %{xml: "<domain/>", start: true})

      for bad <- [
            %{},
            %{xml: ""},
            %{xml: "  "},
            %{xml: 1},
            %{xml: String.duplicate("a", 1_048_577)},
            %{xml: "<d/>", start: 1}
          ] do
        assert {:error, :invalid_params} = Command.build("c", :define_vm, bad)
      end
    end

    test "create_vm needs a valid normalized spec" do
      {:ok, spec} =
        Svmm.Agents.VmSpec.normalize(%{name: "a", memory_bytes: 1_073_741_824, vcpus: 1})

      assert {:ok, %{params: %{spec: ^spec, start: false}}} =
               Command.build("c", :create_vm, %{spec: spec})

      assert {:error, :invalid_params} =
               Command.build("c", :create_vm, %{spec: %{spec | vcpus: 0}})

      assert {:error, :invalid_params} = Command.build("c", :create_vm, %{})

      assert {:error, :invalid_params} =
               Command.build("c", :create_vm, %{spec: spec, start: "yes"})
    end
  end
end
