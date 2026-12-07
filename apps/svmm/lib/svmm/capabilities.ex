defmodule Svmm.Capabilities do
  @moduledoc """
  Feature gates: what a host can do, from what its agent reported
  (`host.capabilities`, see `Svmm.Agents.Ingress`).

  Every gate answers `:yes`, `:no` or `:unknown`. `:unknown` is for an agent that did
  not say (older agent, or libvirt could not answer): the UI then offers the feature and
  lets the agent refuse, instead of hiding it for a fact nobody checked. A gate that is
  `:no` carries a reason from `reason/2` to show next to the disabled control.

  Gates are pure functions of the capabilities map and, for some, of the connection
  type (`:system` or `:session`). The rules follow the Cockpit machines specification
  (`docs/cockpit-spec/vm.md` section 3.3).
  """

  @type answer :: :yes | :no | :unknown
  @type feature ::
          :uefi
          | :tpm
          | :spice
          | :vnc
          | :snapshots
          | :external_snapshots
          | :shared_directories
          | :pxe
          | :add_disk

  @features ~w(uefi tpm spice vnc snapshots external_snapshots shared_directories pxe add_disk)a

  @volume_formats ~w(qcow2 raw)

  @doc """
  The volume and disk image formats to offer on a host: those of `qcow2` and `raw` that its
  `qemu-img` reported. Both when the host did not say (older agents), so nothing is hidden for
  want of information.
  """
  @spec volume_formats(map() | nil) :: [String.t()]
  def volume_formats(caps) do
    case Enum.filter(image_formats(caps), &(&1 in @volume_formats)) do
      [] -> @volume_formats
      formats -> formats
    end
  end

  @doc """
  `:ok`, or `{:error, message}` when the host reported its image formats and `format` is not
  among them. An empty format (the agent's default) and a host that did not report always pass.
  """
  @spec check_format(map() | nil, String.t() | nil) :: :ok | {:error, String.t()}
  def check_format(_caps, format) when format in [nil, ""], do: :ok

  def check_format(caps, format) do
    case image_formats(caps) do
      [] ->
        :ok

      formats when is_list(formats) ->
        if format in formats,
          do: :ok,
          else:
            {:error,
             "this host cannot use the #{format} format (it supports #{Enum.join(formats, ", ")})"}
    end
  end

  defp image_formats(%{image_formats: formats}) when is_list(formats), do: formats
  defp image_formats(_caps), do: []

  @doc "The features that have a gate."
  @spec features() :: [feature()]
  def features, do: @features

  @doc """
  Whether `feature` is available on a host with `capabilities`.

  `connection_type` matters for the features that differ between system and session
  connections (`:shared_directories`, `:pxe`).
  """
  @spec gate(map() | nil, feature(), :system | :session | nil) :: answer()
  def gate(capabilities, feature, connection_type \\ :system)

  def gate(caps, feature, type) when is_map(caps), do: check(caps, domain(caps), feature, type)
  def gate(_caps, _feature, _type), do: :unknown

  @doc "Whether the gate lets the feature through (`:yes` or `:unknown`)."
  @spec allowed?(map() | nil, feature(), :system | :session | nil) :: boolean()
  def allowed?(caps, feature, type \\ :system), do: gate(caps, feature, type) != :no

  @doc "Why a `:no` gate is closed, in a sentence for the operator."
  @spec reason(feature()) :: String.t()
  def reason(:uefi),
    do: "This host has no UEFI firmware installed (for example the OVMF or AAVMF package)."

  def reason(:tpm), do: "This host cannot provide a virtual TPM (is swtpm installed?)."
  def reason(:spice), do: "This host's hypervisor does not support SPICE."
  def reason(:vnc), do: "This host's hypervisor does not support VNC."
  def reason(:snapshots), do: "This host's hypervisor cannot take disk snapshots."

  def reason(:external_snapshots),
    do: "This host's hypervisor does not support external snapshots."

  def reason(:shared_directories),
    do:
      "Shared directories need virtiofs: libvirt 6.8 (system) or 10.0 (session) or newer, a hypervisor " <>
        "that offers it, shared guest memory (memfd) and virtiofsd installed on the host."

  def reason(:pxe), do: "Network boot is only available on system connections."
  def reason(:add_disk), do: "This host reports no disk bus types."

  @doc """
  Parses a version string such as `"10.10.2"` into a comparable `{major, minor, patch}`,
  or `nil` when it is empty or unparsable.
  """
  @spec parse_version(term()) :: {non_neg_integer(), non_neg_integer(), non_neg_integer()} | nil
  def parse_version(version) when is_binary(version) do
    case version |> String.split(".") |> Enum.map(&Integer.parse/1) do
      [{major, _}, {minor, _}, {patch, _}] -> {major, minor, patch}
      [{major, _}, {minor, _}] -> {major, minor, 0}
      [{major, _}] -> {major, 0, 0}
      _ -> nil
    end
  end

  def parse_version(_), do: nil

  # --- gates ---

  defp check(_caps, %{} = d, :uefi, _type), do: yes_no(d[:uefi])
  defp check(_caps, %{} = d, :tpm, _type), do: yes_no(d[:tpm])
  defp check(_caps, %{} = d, :spice, _type), do: yes_no(d[:spice])
  defp check(_caps, %{} = d, :vnc, _type), do: yes_no(d[:vnc])
  defp check(_caps, %{} = d, :snapshots, _type), do: yes_no(d[:disk_snapshot])
  defp check(_caps, %{} = d, :external_snapshots, _type), do: yes_no(d[:external_snapshot])
  defp check(_caps, %{} = d, :add_disk, _type), do: yes_no(d[:disk_bus_types] not in [nil, []])

  defp check(_caps, nil, feature, _type)
       when feature in ~w(uefi tpm spice vnc snapshots external_snapshots add_disk)a, do: :unknown

  defp check(_caps, _domain, :pxe, :session), do: :no
  defp check(_caps, _domain, :pxe, _type), do: :yes

  # The agent said what the hypervisor offers: virtiofs, shared guest memory and the helper.
  defp check(caps, %{filesystem: fs} = d, :shared_directories, _type) when is_boolean(fs) do
    memory = d[:memory_backing_sources] || []

    yes_no(
      fs and "virtiofs" in (d[:filesystem_drivers] || []) and
        (memory == [] or Enum.any?(memory, &(&1 in ["memfd", "file"]))) and
        "virtiofsd" in (caps[:available_tools] || [])
    )
  end

  defp check(caps, _domain, :shared_directories, type) do
    case {parse_version(caps[:libvirt_version]), type} do
      {nil, _} -> :unknown
      {version, :session} -> yes_no(version >= {10, 0, 0})
      {version, _} -> yes_no(version >= {6, 8, 0})
    end
  end

  defp domain(caps) do
    case caps[:domain] do
      %{} = d when map_size(d) > 0 -> d
      _ -> nil
    end
  end

  defp yes_no(true), do: :yes
  defp yes_no(_), do: :no
end
