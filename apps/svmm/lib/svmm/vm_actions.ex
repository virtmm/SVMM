defmodule Svmm.VmActions do
  @moduledoc """
  What an operator may ask of one VM, shared by the UI and the REST API: the power actions
  with the power states that allow them, and the checks an edited definition must pass.
  """

  # name => {command action, params}
  @power %{
    "start" => {:start_vm, %{}},
    "resume" => {:resume_vm, %{}},
    "pause" => {:pause_vm, %{}},
    "reboot" => {:reboot_vm, %{}},
    "stop" => {:stop_vm, %{force: false}},
    "force_stop" => {:stop_vm, %{force: true}}
  }

  # Which actions a power state allows.
  @allowed %{
    running: ~w(pause reboot stop force_stop),
    blocked: ~w(pause reboot stop force_stop),
    paused: ~w(resume force_stop),
    shutdown: ~w(force_stop),
    crashed: ~w(force_stop),
    shutoff: ~w(start)
  }

  @doc "The power action names."
  @spec power_names() :: [String.t()]
  def power_names, do: @power |> Map.keys() |> Enum.sort()

  @doc "The command `{action, params}` of a power action name."
  @spec power(String.t()) :: {:ok, {atom(), map()}} | :error
  def power(name), do: Map.fetch(@power, name)

  @doc "The action names a power state allows."
  @spec allowed(atom()) :: [String.t()]
  def allowed(state), do: Map.get(@allowed, state, [])

  @doc """
  Checks an edited definition of `vm`: it must parse, keep the name and the UUID, and not
  leave VNC open to the network.
  """
  @spec check_edit(String.t(), %{name: String.t(), uuid: String.t()}) ::
          :ok | {:error, String.t()}
  def check_edit(xml, vm) do
    case Svmm.VmDevices.identity(xml) do
      :error ->
        {:error, "That is not valid XML."}

      {:ok, %{name: name}} when name != vm.name ->
        {:error, "The name must stay #{vm.name}: renaming a VM is not supported here."}

      {:ok, %{uuid: uuid}} when uuid not in ["", vm.uuid] ->
        {:error, "The UUID must stay #{vm.uuid}."}

      {:ok, _} ->
        case Svmm.VmDevices.vnc_exposed(xml) do
          nil ->
            :ok

          address ->
            {:error,
             "The VNC display listens on #{address}: its console could not be opened. " <>
               "Set listen to 127.0.0.1 (or use a unix socket)."}
        end
    end
  end

  @doc """
  The file disks of `vm` as the delete dialog and the API offer them. What only this VM uses
  is `checked?`; a CD-ROM or ISO, a read-only or shareable image are not; an image another VM
  of the same host uses is `taken?` and can never be removed with this VM.
  """
  @spec delete_disks(map()) :: [map()]
  def delete_disks(vm) do
    others =
      Svmm.Inventory.list_vms()
      |> Enum.filter(&(&1.agent_id == vm.agent_id and &1.uuid != vm.uuid))
      |> Enum.flat_map(fn other ->
        case Svmm.VmDevices.parse(other.xml) do
          {:ok, %{disks: disks}} -> for d <- disks, d.source != "", do: {d.source, other.name}
          _ -> []
        end
      end)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    case Svmm.VmDevices.parse(vm.xml) do
      {:ok, %{disks: disks}} ->
        for d <- disks, d.type == "file", d.source != "" do
          users = Map.get(others, d.source, [])

          %{
            path: d.source,
            target: d.target,
            checked?: users == [] and d.device == "disk" and not d.readonly? and not d.shareable?,
            taken?: users != [],
            note: delete_note(d, users)
          }
        end

      _ ->
        []
    end
  end

  defp delete_note(_disk, [_ | _] = users), do: "used by #{Enum.join(users, ", ")}: it stays"
  defp delete_note(%{device: device}, _) when device != "disk", do: "CD-ROM or floppy"
  defp delete_note(%{readonly?: true}, _), do: "read-only"
  defp delete_note(%{shareable?: true}, _), do: "shareable"
  defp delete_note(_disk, _users), do: "only this VM uses it"
end
