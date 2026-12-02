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
  alias Svmm.Inventory
  alias SvmmScheduler.Placement

  @type reason ::
          :vm_not_found
          | :ambiguous_vm
          | :host_offline
          | :agent_required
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
end
