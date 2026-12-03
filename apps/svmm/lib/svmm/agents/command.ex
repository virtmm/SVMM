defmodule Svmm.Agents.Command do
  @moduledoc """
  Outbound command sent to an agent.

  Supported actions and their params (atom keys):

    * `:ping` - `echo` (string, optional); the agent echoes it back
    * `:start_vm` - `vm_uuid` (required)
    * `:stop_vm` - `vm_uuid` (required), `force` (boolean, default `false`)
    * `:reboot_vm` - `vm_uuid` (required); graceful reboot of a running VM
    * `:pause_vm` - `vm_uuid` (required); suspends a running VM in memory
    * `:resume_vm` - `vm_uuid` (required); resumes a paused VM
    * `:open_console` - `vm_uuid` and `session_key` (both required); the agent opens a VNC
      console tunnel to the server. Create the session with `Svmm.Console` first; the
      scheduler does (`SvmmScheduler.open_console/2`).
    * `:full_refresh` - none; the agent resends registration, VMs and sync

  Build commands with `build/3`, which validates them. The `id` identifies the
  command end to end: it is what the agent echoes back in its result.
  """

  @enforce_keys [:action]
  defstruct [:action, params: %{}, id: nil]

  @type action ::
          :ping
          | :start_vm
          | :stop_vm
          | :reboot_vm
          | :pause_vm
          | :resume_vm
          | :open_console
          | :full_refresh
  @type t :: %__MODULE__{
          action: action() | atom() | String.t(),
          params: map(),
          id: String.t() | nil
        }

  @actions [
    :ping,
    :start_vm,
    :stop_vm,
    :reboot_vm,
    :pause_vm,
    :resume_vm,
    :open_console,
    :full_refresh
  ]
  @vm_actions [:start_vm, :reboot_vm, :pause_vm, :resume_vm]

  @doc "The actions the protocol supports."
  @spec actions() :: [action()]
  def actions, do: @actions

  @doc "Validates `action` and `params` and returns the command with its params normalized."
  @spec build(String.t(), action() | term(), map()) ::
          {:ok, t()} | {:error, :unknown_action | :invalid_params}
  def build(id, action, params) when is_binary(id) and action in @actions and is_map(params) do
    with {:ok, params} <- normalize(action, params) do
      {:ok, %__MODULE__{id: id, action: action, params: params}}
    end
  end

  def build(_id, action, _params) when action in @actions, do: {:error, :invalid_params}
  def build(_id, _action, _params), do: {:error, :unknown_action}

  defp normalize(:ping, params) do
    case Map.get(params, :echo, "") do
      echo when is_binary(echo) -> {:ok, %{echo: echo}}
      _ -> {:error, :invalid_params}
    end
  end

  defp normalize(action, params) when action in @vm_actions do
    with {:ok, uuid} <- vm_uuid(params), do: {:ok, %{vm_uuid: uuid}}
  end

  defp normalize(:stop_vm, params) do
    with {:ok, uuid} <- vm_uuid(params),
         force when is_boolean(force) <- Map.get(params, :force, false) do
      {:ok, %{vm_uuid: uuid, force: force}}
    else
      {:error, _} = error -> error
      _ -> {:error, :invalid_params}
    end
  end

  defp normalize(:open_console, params) do
    with {:ok, uuid} <- vm_uuid(params),
         key when is_binary(key) and key != "" <- Map.get(params, :session_key) do
      {:ok, %{vm_uuid: uuid, session_key: key}}
    else
      {:error, _} = error -> error
      _ -> {:error, :invalid_params}
    end
  end

  defp normalize(:full_refresh, _params), do: {:ok, %{}}

  defp vm_uuid(params) do
    case Map.get(params, :vm_uuid) do
      uuid when is_binary(uuid) and uuid != "" -> {:ok, uuid}
      _ -> {:error, :invalid_params}
    end
  end
end
