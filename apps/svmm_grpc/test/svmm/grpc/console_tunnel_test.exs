defmodule Svmm.Grpc.ConsoleTunnelTest do
  use ExUnit.Case, async: false

  alias Svmm.Agent.V1.AgentService.Stub
  alias Svmm.Agent.V1.ConsoleFrame
  alias Svmm.Console

  setup do
    {:ok, socket} = :gen_tcp.listen(0, [:binary, active: false])
    {:ok, port} = :inet.port(socket)
    :ok = :gen_tcp.close(socket)

    start_supervised!(
      {GRPC.Server.Supervisor, endpoint: Svmm.Grpc.Endpoint, port: port, start_server: true}
    )

    {:ok, channel} = GRPC.Stub.connect("localhost:#{port}")
    on_exit(fn -> GRPC.Stub.disconnect(channel) end)

    {:ok, session} = Console.create(%{agent_id: "a-#{port}", vm_uuid: "vm-1", owner: "alice"})
    on_exit(fn -> Console.close(session.id) end)
    %{channel: channel, session: session}
  end

  defp recv_data(reply_stream) do
    {:ok, replies} = reply_stream
    {:ok, %ConsoleFrame{data: data}} = Enum.at(replies, 0)
    data
  end

  test "bytes flow between the agent's stream and the browser side", %{
    channel: channel,
    session: session
  } do
    {:ok, _} = Console.attach_browser(session.id, "alice", self())

    stream = Stub.console_tunnel(channel)
    GRPC.Stub.send_request(stream, %ConsoleFrame{session_key: session.agent_key})
    GRPC.Stub.send_request(stream, %ConsoleFrame{data: "RFB 003.008\n"})

    # agent -> browser
    assert_receive {:console_data, id, "RFB 003.008\n"}, 5_000
    assert id == session.id

    # browser -> agent
    assert :ok = Console.send_to(session.id, :browser, "RFB 003.008\n")
    GRPC.Stub.end_stream(stream)
    assert "RFB 003.008\n" = stream |> GRPC.Stub.recv() |> recv_data()
  end

  test "the stream is refused without a valid key", %{channel: channel} do
    stream = Stub.console_tunnel(channel)
    GRPC.Stub.send_request(stream, %ConsoleFrame{session_key: "not-a-key"}, end_stream: true)

    assert {:error, %GRPC.RPCError{status: status}} = GRPC.Stub.recv(stream)
    assert status == GRPC.Status.unauthenticated()
  end

  test "the agent hanging up closes the session for the browser", %{
    channel: channel,
    session: session
  } do
    {:ok, _} = Console.attach_browser(session.id, "alice", self())

    stream = Stub.console_tunnel(channel)
    GRPC.Stub.send_request(stream, %ConsoleFrame{session_key: session.agent_key})
    GRPC.Stub.send_request(stream, %ConsoleFrame{data: "x"})
    assert_receive {:console_data, _, "x"}, 5_000

    GRPC.Stub.end_stream(stream)
    assert_receive {:console_closed, id}, 5_000
    assert id == session.id
  end

  test "a key works once", %{channel: channel, session: session} do
    first = Stub.console_tunnel(channel)
    GRPC.Stub.send_request(first, %ConsoleFrame{session_key: session.agent_key})
    GRPC.Stub.send_request(first, %ConsoleFrame{data: "x"})
    {:ok, _} = Console.attach_browser(session.id, "alice", self())
    assert_receive {:console_data, _, "x"}, 5_000

    second = Stub.console_tunnel(channel)

    GRPC.Stub.send_request(second, %ConsoleFrame{session_key: session.agent_key},
      end_stream: true
    )

    assert {:error, %GRPC.RPCError{}} = GRPC.Stub.recv(second)
    GRPC.Stub.end_stream(first)
  end
end
