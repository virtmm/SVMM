defmodule Svmm.AgentsTest do
  use ExUnit.Case, async: false

  alias Svmm.Agents
  alias Svmm.Agents.{Command, Commands}

  defmodule FakeTransport do
    @moduledoc false
    @behaviour Svmm.Agents.Transport

    @impl true
    def send_command(agent_id, command) do
      send(Application.get_env(:svmm, :test_pid), {:sent, agent_id, command})
      Application.get_env(:svmm, :test_send_result, :ok)
    end

    @impl true
    def connected?(_agent_id), do: true

    @impl true
    def connected_count, do: 1
  end

  setup do
    previous = Application.fetch_env(:svmm, :agent_transport)
    Application.put_env(:svmm, :agent_transport, FakeTransport)
    Application.put_env(:svmm, :test_pid, self())

    on_exit(fn ->
      Application.delete_env(:svmm, :test_pid)
      Application.delete_env(:svmm, :test_send_result)

      case previous do
        {:ok, value} -> Application.put_env(:svmm, :agent_transport, value)
        :error -> Application.delete_env(:svmm, :agent_transport)
      end
    end)
  end

  test "command/3 tracks the command as pending and sends it with the same id" do
    assert {:ok, id} = Agents.command("agent-x", :start_vm, %{vm_uuid: "u1"})
    assert id =~ ~r/^cmd-[0-9a-f]{16}$/

    assert_receive {:sent, "agent-x",
                    %Command{id: ^id, action: :start_vm, params: %{vm_uuid: "u1"}}}

    assert %{status: :pending, agent_id: "agent-x", action: :start_vm} = Agents.command_status(id)
  end

  test "ids are unique" do
    {:ok, a} = Agents.command("agent-x", :ping)
    {:ok, b} = Agents.command("agent-x", :ping)
    refute a == b
  end

  test "an invalid command is rejected before anything is tracked or sent" do
    assert {:error, :invalid_params} = Agents.command("agent-x", :start_vm, %{})
    assert {:error, :unknown_action} = Agents.command("agent-x", :reboot)
    refute_receive {:sent, _, _}, 50
  end

  test "a failed send is not left pending" do
    Application.put_env(:svmm, :test_send_result, {:error, :not_connected})

    assert {:error, :not_connected} = Agents.command("agent-x", :ping)
    assert_receive {:sent, "agent-x", %Command{id: id}}
    assert Agents.command_status(id) == nil
  end

  test "the result completes the command" do
    {:ok, id} = Agents.command("agent-x", :ping, %{echo: "hi"})

    Commands.complete(id, "agent-x", %{status: :ok, error_code: nil, message: "", data: %{}})
    assert %{status: :ok} = Agents.command_status(id)
  end

  test "connected?/1 asks the transport" do
    assert Agents.connected?("anyone")
  end
end
