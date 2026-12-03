defmodule Svmm.ConsoleTest do
  use ExUnit.Case, async: false

  alias Svmm.Console

  defp session(owner \\ "alice", agent \\ "a-#{System.unique_integer([:positive])}") do
    {:ok, s} = Console.create(%{agent_id: agent, vm_uuid: "vm-1", owner: owner})
    on_exit(fn -> Console.close(s.id) end)
    s
  end

  # An attached side is a process; the test process plays the browser and a task the agent.
  defp spawn_peer do
    parent = self()

    pid =
      spawn_link(fn ->
        receive do
          {:forward_to, to} ->
            loop(to)
        end
      end)

    send(pid, {:forward_to, parent})
    pid
  end

  defp loop(to) do
    receive do
      msg ->
        send(to, {:peer_got, msg})
        loop(to)
    end
  end

  test "ids and agent keys are distinct secrets" do
    s = session()
    assert s.id != s.agent_key
    assert byte_size(s.id) >= 43
  end

  test "bytes flow both ways once both sides attached" do
    s = session()
    agent = spawn_peer()

    assert {:ok, id} = Console.attach_agent(s.agent_key, agent)
    assert id == s.id
    assert {:ok, %{vm_uuid: "vm-1"}} = Console.attach_browser(s.id, "alice", self())

    assert :ok = Console.send_to(s.id, :agent, "RFB 003.008\n")
    assert_receive {:console_data, id, "RFB 003.008\n"}
    assert id == s.id

    assert :ok = Console.send_to(s.id, :browser, "hello")
    assert_receive {:peer_got, {:console_data, _, "hello"}}
  end

  test "bytes sent before the other side attached are delivered in order on attach" do
    s = session()
    assert :ok = Console.send_to(s.id, :agent, "RFB ")
    assert :ok = Console.send_to(s.id, :agent, "003.008\n")

    {:ok, _} = Console.attach_browser(s.id, "alice", self())
    assert_receive {:console_data, _, "RFB "}
    assert_receive {:console_data, _, "003.008\n"}

    # Delivered once, not again on the next attach.
    agent = spawn_peer()
    {:ok, _} = Console.attach_agent(s.agent_key, agent)
    refute_receive {:console_data, _, _}, 50
  end

  test "the buffer is bounded" do
    s = session()
    chunk = :binary.copy("x", 100 * 1024)
    assert :ok = Console.send_to(s.id, :agent, chunk)
    assert :ok = Console.send_to(s.id, :agent, chunk)
    assert {:error, :buffer_full} = Console.send_to(s.id, :agent, chunk)
    # The other direction has its own budget.
    assert :ok = Console.send_to(s.id, :browser, chunk)
  end

  test "sending to a session that is gone is an error" do
    assert {:error, :unknown_session} = Console.send_to("gone", :browser, "x")
  end

  test "the agent key is single use and unknown keys are refused" do
    s = session()
    assert {:ok, _} = Console.attach_agent(s.agent_key, spawn_peer())
    assert {:error, :unknown_session} = Console.attach_agent(s.agent_key, spawn_peer())
    assert {:error, :unknown_session} = Console.attach_agent("nope", spawn_peer())
    # The browser's id does not work as an agent key.
    assert {:error, :unknown_session} = Console.attach_agent(s.id, spawn_peer())
  end

  test "only the owner attaches, and only once" do
    s = session("alice")
    assert {:error, :forbidden} = Console.attach_browser(s.id, "mallory", self())
    assert {:ok, _} = Console.attach_browser(s.id, "alice", self())
    assert {:error, :unknown_session} = Console.attach_browser(s.id, "alice", spawn_peer())
    assert {:error, :unknown_session} = Console.attach_browser("nope", "alice", self())
  end

  test "when one side dies the other is told and the session is gone" do
    s = session()
    agent = spawn(fn -> Process.sleep(:infinity) end)
    {:ok, _} = Console.attach_agent(s.agent_key, agent)
    {:ok, _} = Console.attach_browser(s.id, "alice", self())

    Process.exit(agent, :kill)
    assert_receive {:console_closed, id}
    assert id == s.id
    assert {:error, :unknown_session} = Console.attach_browser(s.id, "alice", self())
    assert {:error, :unknown_session} = Console.send_to(s.id, :browser, "x")
  end

  test "close/1 tells both sides" do
    s = session()
    agent = spawn_peer()
    {:ok, _} = Console.attach_agent(s.agent_key, agent)
    {:ok, _} = Console.attach_browser(s.id, "alice", self())

    Console.close(s.id)
    assert_receive {:console_closed, _}
    assert_receive {:peer_got, {:console_closed, _}}
  end

  test "a session not fully attached in time expires" do
    s = session()
    {:ok, _} = Console.attach_browser(s.id, "alice", self())

    Console.sweep(DateTime.add(DateTime.utc_now(), 3600))
    assert_receive {:console_closed, _}
    assert {:error, :unknown_session} = Console.attach_agent(s.agent_key, spawn_peer())
  end

  test "a fully attached session does not expire" do
    s = session()
    {:ok, _} = Console.attach_agent(s.agent_key, spawn_peer())
    {:ok, _} = Console.attach_browser(s.id, "alice", self())

    Console.sweep(DateTime.add(DateTime.utc_now(), 3600))
    assert :ok = Console.send_to(s.id, :agent, "still here")
  end

  test "a session remembers its kind and hands it to the browser side" do
    {:ok, s} = Console.create(%{agent_id: "a", vm_uuid: "vm-1", owner: "alice", kind: :serial})
    on_exit(fn -> Console.close(s.id) end)
    assert {:ok, %{kind: :serial}} = Console.attach_browser(s.id, "alice", self())

    {:ok, v} = Console.create(%{agent_id: "a", vm_uuid: "vm-1", owner: "alice"})
    on_exit(fn -> Console.close(v.id) end)
    assert {:ok, %{kind: :vnc}} = Console.attach_browser(v.id, "alice", self())
  end

  test "per-owner and per-agent limits" do
    for _ <- 1..5, do: session("limited")

    assert {:error, :too_many_sessions} =
             Console.create(%{agent_id: "x", vm_uuid: "v", owner: "limited"})

    agent = "busy-#{System.unique_integer([:positive])}"
    for i <- 1..20, do: session("owner-#{i}-#{agent}", agent)

    assert {:error, :too_many_sessions} =
             Console.create(%{agent_id: agent, vm_uuid: "v", owner: "someone"})
  end
end
