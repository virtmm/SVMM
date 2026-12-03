defmodule SvmmScheduler.Placement do
  @moduledoc """
  Chooses the agent that runs an action. Pure: it reads the VM list it is given.

    * VM actions (`:start_vm`, `:stop_vm`, `:reboot_vm`, `:pause_vm`, `:resume_vm`)
      run on the agent that owns the VM. The VM must be known, and its host alive.
    * `:open_console` runs on the agent that owns the VM too, but only over a **system**
      connection: a user-level (session) libvirt does not offer consoles.
    * `:ping` and `:full_refresh` are about one agent, so the caller must name it
      (`agent_id`).

  Anything else is refused here. Creating a VM will be added as a clause that picks
  a host among the live ones.
  """

  @vm_actions [:start_vm, :stop_vm, :reboot_vm, :pause_vm, :resume_vm, :open_console]
  @agent_actions [:ping, :full_refresh]

  @doc "Actions that target an existing VM."
  @spec vm_actions() :: [atom()]
  def vm_actions, do: @vm_actions

  @doc """
  Returns the agent id to run `action` on. `pin` is the agent the caller asked for,
  or `nil`. `vms` is `Svmm.Inventory.list_vms/0`.
  """
  @spec target(atom(), map(), String.t() | nil, [map()]) ::
          {:ok, String.t()}
          | {:error,
             :vm_not_found
             | :ambiguous_vm
             | :host_offline
             | :agent_required
             | :console_unsupported}
          | {:error, :unknown_action | :invalid_params}
  def target(action, params, pin, vms) when action in @vm_actions do
    case Map.get(params, :vm_uuid) do
      uuid when is_binary(uuid) and uuid != "" -> owner(vms, uuid, pin, action)
      _ -> {:error, :invalid_params}
    end
  end

  def target(action, _params, pin, _vms) when action in @agent_actions do
    if is_binary(pin) and pin != "", do: {:ok, pin}, else: {:error, :agent_required}
  end

  def target(_action, _params, _pin, _vms), do: {:error, :unknown_action}

  defp owner(vms, uuid, pin, action) do
    candidates =
      Enum.filter(vms, fn vm -> vm.uuid == uuid and (pin == nil or vm.agent_id == pin) end)

    case candidates do
      [] ->
        {:error, :vm_not_found}

      [%{alive?: true, connection_type: type}] when action == :open_console and type != :system ->
        {:error, :console_unsupported}

      [%{alive?: true, agent_id: agent_id}] ->
        {:ok, agent_id}

      [_offline] ->
        {:error, :host_offline}

      _several ->
        {:error, :ambiguous_vm}
    end
  end
end
