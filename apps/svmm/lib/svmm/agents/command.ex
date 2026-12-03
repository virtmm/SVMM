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
    * `:open_console` - `vm_uuid` and `session_key` (both required) and `kind` (`:vnc`, the
      default, or `:serial`); the agent opens a console tunnel to the server. Create the session with `Svmm.Console` first; the
      scheduler does (`SvmmScheduler.open_console/2`).
    * `:define_vm` - `xml` (required, at most 1 MiB), `start` (boolean, default `false`); the agent
      defines a VM from raw libvirt XML, untouched. The result data has `vm_uuid` and `name`.
    * `:create_vm` - `spec` (a normalized `Svmm.Agents.VmSpec`), `start` (boolean, default `false`);
      the agent builds the XML and the disk itself. Same result data.
    * `:full_refresh` - none; the agent resends registration, VMs and sync

  Build commands with `build/3`, which validates them. The `id` identifies the
  command end to end: it is what the agent echoes back in its result.
  """

  alias Svmm.Agents.VmSpec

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
          | :define_vm
          | :create_vm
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
    :define_vm,
    :create_vm,
    :full_refresh
  ]
  @max_xml 1_048_576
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
         key when is_binary(key) and key != "" <- Map.get(params, :session_key),
         kind when kind in [:vnc, :serial] <- Map.get(params, :kind, :vnc) do
      {:ok, %{vm_uuid: uuid, session_key: key, kind: kind}}
    else
      {:error, _} = error -> error
      _ -> {:error, :invalid_params}
    end
  end

  defp normalize(:define_vm, params) do
    with xml when is_binary(xml) <- Map.get(params, :xml),
         true <- String.trim(xml) != "" and byte_size(xml) <= @max_xml,
         start when is_boolean(start) <- Map.get(params, :start, false) do
      {:ok, %{xml: xml, start: start}}
    else
      _ -> {:error, :invalid_params}
    end
  end

  defp normalize(:create_vm, params) do
    with spec when is_map(spec) <- Map.get(params, :spec),
         true <- VmSpec.valid?(spec),
         start when is_boolean(start) <- Map.get(params, :start, false) do
      {:ok, %{spec: spec, start: start}}
    else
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
