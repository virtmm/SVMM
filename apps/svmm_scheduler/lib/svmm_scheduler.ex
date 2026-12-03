defmodule SvmmScheduler do
  @moduledoc """
  The one way to ask for something to be done on a VM or a host.

  Callers (the UI, the REST API, the CLI) say **what** they want, for example
  `:reboot_vm` for a VM, and never **which agent** runs it. The scheduler decides
  that with `SvmmScheduler.Placement`, checks that the target can take the work,
  and only then hands the command to the agent layer (`Svmm.Agents.command/3`).

  Today every action targets a VM or agent that already exists, so placement is
  "the agent that owns it". Creating a VM will have no owner yet: that is where the
  scheduler will choose a host (capacity, cluster, capabilities), without any caller
  changing. For that reason nothing outside this app should call
  `Svmm.Agents.command/3` directly.

  The result is not awaited. Follow it with `Svmm.Agents.command_status/1` or on
  `Svmm.Agents.Commands.topic/0`.
  """

  alias Svmm.Agents
  alias Svmm.Console
  alias Svmm.Inventory
  alias SvmmScheduler.Placement

  @type reason ::
          :vm_not_found
          | :ambiguous_vm
          | :host_offline
          | :agent_required
          | :console_unsupported
          | :too_many_sessions
          | :unknown_action
          | :invalid_params
          | :not_connected
          | :no_transport
          | term()

  @doc """
  Schedules `action` and returns the command id and the agent chosen.

  `params` are the command's params (see `Svmm.Agents.Command`). Optional
  `:agent_id` pins the target when the caller knows it, for example the connection
  a VM page was opened for; the scheduler still checks it.
  """
  @spec submit(atom(), map()) ::
          {:ok, %{id: String.t(), agent_id: String.t()}} | {:error, reason()}
  def submit(action, params \\ %{}) when is_map(params) do
    {pin, params} = Map.pop(params, :agent_id)

    with {:ok, agent_id} <- Placement.target(action, params, pin, Inventory.list_vms()),
         {:ok, id} <- Agents.command(agent_id, action, params) do
      {:ok, %{id: id, agent_id: agent_id}}
    end
  end

  @doc """
  Opens a VNC console to a VM for `owner` (the user who will watch it).

  Places the work like any other action (the VM's own agent, over a system
  connection), creates the console session and sends the agent its key. Returns
  the session `id` for the browser side to attach to (`Svmm.Console.attach_browser/3`)
  and the command to follow: the agent answers it with an error when the VM is off
  or has no console it may relay.

  Options: `:owner` (required) and `:agent_id` (pin the connection).
  """
  @spec open_console(String.t(), keyword()) ::
          {:ok, %{session_id: String.t(), command_id: String.t(), agent_id: String.t()}}
          | {:error, reason()}
  def open_console(vm_uuid, opts) when is_binary(vm_uuid) do
    owner = Keyword.fetch!(opts, :owner)
    params = %{vm_uuid: vm_uuid}

    with {:ok, agent_id} <-
           Placement.target(:open_console, params, opts[:agent_id], Inventory.list_vms()),
         {:ok, session} <- Console.create(%{agent_id: agent_id, vm_uuid: vm_uuid, owner: owner}) do
      case Agents.command(
             agent_id,
             :open_console,
             Map.put(params, :session_key, session.agent_key)
           ) do
        {:ok, command_id} ->
          {:ok, %{session_id: session.id, command_id: command_id, agent_id: agent_id}}

        {:error, _reason} = error ->
          # Nothing reached the agent: do not leave a session waiting for it.
          Console.close(session.id)
          error
      end
    end
  end
end
