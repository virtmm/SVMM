defmodule Svmm.Agents.CommandsTest do
  use ExUnit.Case, async: true

  alias Svmm.Agents.{Command, Commands}

  setup do
    name = :"commands_#{System.unique_integer([:positive])}"
    # sweep_ms: nil disables the timer; tests call sweep/2 with a chosen time.
    start_supervised!({Commands, name: name, sweep_ms: nil})
    Phoenix.PubSub.subscribe(Svmm.PubSub, Commands.topic())
    %{server: name}
  end

  defp cmd(id, action \\ :ping, params \\ %{}),
    do: %Command{id: id, action: action, params: params}

  defp ok_result, do: %{status: :ok, error_code: nil, message: "", data: %{"echo" => "hi"}}

  test "a console session key is not kept in the record", %{server: s} do
    :ok =
      Commands.track(
        cmd("c1", :open_console, %{vm_uuid: "u", session_key: "secret"}),
        "agent-1",
        s
      )

    assert %{params: params} = Commands.get("c1", s)
    assert params == %{vm_uuid: "u"}
  end

  test "a tracked command is pending and broadcast", %{server: s} do
    :ok = Commands.track(cmd("c1", :start_vm, %{vm_uuid: "u"}), "agent-1", s)

    assert %{id: "c1", agent_id: "agent-1", action: :start_vm, status: :pending, result: nil} =
             Commands.get("c1", s)

    assert_receive {:command_updated, %{id: "c1", status: :pending}}
  end

  test "the agent's result completes it, once", %{server: s} do
    :ok = Commands.track(cmd("c1"), "agent-1", s)

    assert :ok = Commands.complete("c1", "agent-1", ok_result(), s)

    assert %{status: :ok, result: %{data: %{"echo" => "hi"}}, completed_at: %DateTime{}} =
             Commands.get("c1", s)

    assert_receive {:command_updated, %{id: "c1", status: :ok}}

    assert {:error, :not_pending} = Commands.complete("c1", "agent-1", ok_result(), s)
  end

  test "an error result marks the command as failed", %{server: s} do
    :ok = Commands.track(cmd("c1"), "agent-1", s)
    error = %{status: :error, error_code: :not_found, message: "no vm", data: %{}}

    :ok = Commands.complete("c1", "agent-1", error, s)
    assert %{status: :error, result: %{error_code: :not_found}} = Commands.get("c1", s)
  end

  test "unknown commands and other agents are rejected", %{server: s} do
    :ok = Commands.track(cmd("c1"), "agent-1", s)

    assert {:error, :unknown_command} = Commands.complete("nope", "agent-1", ok_result(), s)
    assert {:error, :wrong_agent} = Commands.complete("c1", "agent-2", ok_result(), s)
    assert %{status: :pending} = Commands.get("c1", s)
  end

  test "pending commands time out after the TTL", %{server: s} do
    :ok = Commands.track(cmd("c1"), "agent-1", s)
    %{sent_at: sent} = Commands.get("c1", s)

    :ok = Commands.sweep(s, DateTime.add(sent, 59, :second))
    assert %{status: :pending} = Commands.get("c1", s)

    :ok = Commands.sweep(s, DateTime.add(sent, 60, :second))
    assert %{status: :timeout, completed_at: %DateTime{}} = Commands.get("c1", s)
    assert_receive {:command_updated, %{id: "c1", status: :timeout}}

    # A late result does not resurrect it.
    assert {:error, :not_pending} = Commands.complete("c1", "agent-1", ok_result(), s)
  end

  test "finished commands are purged after the retention period", %{server: s} do
    :ok = Commands.track(cmd("c1"), "agent-1", s)
    :ok = Commands.complete("c1", "agent-1", ok_result(), s)
    %{completed_at: done} = Commands.get("c1", s)

    :ok = Commands.sweep(s, DateTime.add(done, 599, :second))
    assert Commands.get("c1", s)

    :ok = Commands.sweep(s, DateTime.add(done, 600, :second))
    assert Commands.get("c1", s) == nil
  end

  test "discard forgets a command that was never sent", %{server: s} do
    :ok = Commands.track(cmd("c1"), "agent-1", s)
    :ok = Commands.discard("c1", s)
    assert Commands.get("c1", s) == nil
  end

  test "list, newest first, optionally per agent", %{server: s} do
    :ok = Commands.track(cmd("c1"), "agent-1", s)
    Process.sleep(2)
    :ok = Commands.track(cmd("c2"), "agent-2", s)
    Process.sleep(2)
    :ok = Commands.track(cmd("c3"), "agent-1", s)

    assert s |> then(&Commands.list(nil, &1)) |> Enum.map(& &1.id) == ["c3", "c2", "c1"]
    assert Commands.list("agent-1", s) |> Enum.map(& &1.id) == ["c3", "c1"]
    assert Commands.list("nobody", s) == []
  end

  test "the periodic sweep runs on the configured interval" do
    name = :"commands_timer_#{System.unique_integer([:positive])}"
    previous = Application.get_env(:svmm, :command_ttl_s)
    Application.put_env(:svmm, :command_ttl_s, 0)
    on_exit(fn -> restore(:command_ttl_s, previous) end)

    start_supervised!({Commands, name: name, sweep_ms: 20}, id: :timer_commands)
    :ok = Commands.track(cmd("c1"), "agent-1", name)

    assert_eventually(fn -> Commands.get("c1", name).status == :timeout end)
  end

  defp restore(key, nil), do: Application.delete_env(:svmm, key)
  defp restore(key, value), do: Application.put_env(:svmm, key, value)

  defp assert_eventually(fun, tries \\ 50) do
    cond do
      fun.() -> :ok
      tries == 0 -> flunk("condition not met")
      true -> Process.sleep(20) && assert_eventually(fun, tries - 1)
    end
  end
end
