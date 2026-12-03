defmodule Svmm.Agents.CommandTest do
  use ExUnit.Case, async: true

  alias Svmm.Agents.Command

  test "lists the supported actions" do
    assert Command.actions() == [
             :ping,
             :start_vm,
             :stop_vm,
             :reboot_vm,
             :pause_vm,
             :resume_vm,
             :open_console,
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

  test "full_refresh takes no params" do
    assert {:ok, %{params: %{}}} = Command.build("c1", :full_refresh, %{anything: 1})
  end

  test "unknown actions and bad arguments" do
    assert {:error, :unknown_action} = Command.build("c1", :reboot, %{})
    assert {:error, :unknown_action} = Command.build("c1", "start_vm", %{})
    assert {:error, :invalid_params} = Command.build("c1", :ping, "not a map")
    assert {:error, :invalid_params} = Command.build(nil, :ping, %{})
  end
end
