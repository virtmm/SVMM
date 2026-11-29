defmodule Svmm.Agents do
  @moduledoc """
  Context facade for working with agents in the SVMM cluster.
  """

  alias Svmm.Agents.{Command, Commands, Registry, Transport}

  @doc """
  Sends a command to an agent and returns its id straight away.

  The result is not awaited: it arrives later as a `command_result` event, and the
  command's progress (`:pending`, `:ok`, `:error`, `:timeout`) is available from
  `command_status/1` and as `{:command_updated, record}` on `Svmm.Agents.Commands.topic/0`.

  Fails fast, and tracks nothing, when the command is invalid or no stream to the
  agent is open (`{:error, :not_connected}`, or `:no_transport` without an adapter).
  """
  @spec command(String.t(), Command.action() | term(), map()) ::
          {:ok, String.t()} | {:error, :unknown_action | :invalid_params | term()}
  def command(agent_id, action, params \\ %{}) do
    id = "cmd-" <> (:crypto.strong_rand_bytes(8) |> Base.encode16(case: :lower))

    with {:ok, cmd} <- Command.build(id, action, params) do
      # Track before sending so a very fast result always finds its command.
      :ok = Commands.track(cmd, agent_id)

      case Transport.send_command(agent_id, cmd) do
        :ok ->
          {:ok, id}

        {:error, _reason} = error ->
          Commands.discard(id)
          error
      end
    end
  end

  @spec command_status(String.t()) :: Commands.command_record() | nil
  def command_status(id), do: Commands.get(id)

  @spec list_agents() :: [map()]
  def list_agents do
    Registry.list_agents()
  end

  @spec get_agent(String.t()) :: map() | nil
  def get_agent(agent_id) do
    Registry.get_agent(agent_id)
  end

  @spec connected?(String.t()) :: boolean()
  def connected?(agent_id) do
    Transport.connected?(agent_id)
  end
end
