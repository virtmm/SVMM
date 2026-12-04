defmodule Svmm.VmDevices do
  @moduledoc """
  The disks and network interfaces of a VM, read from its libvirt domain XML.

  Everything the page shows about a VM's devices is in the XML the agent already
  reports, so no extra agent message is needed. Parsing is done with OTP's `:xmerl`
  (nothing to install). The XML may have been written by an operator (`define_vm`), so
  documents with a DTD or entities are refused before parsing, which closes the entity
  expansion attacks, and anything that does not parse gives `{:error, :invalid_xml}`
  instead of raising.
  """

  @type disk :: %{
          device: String.t(),
          target: String.t(),
          bus: String.t(),
          format: String.t(),
          source: String.t(),
          readonly?: boolean()
        }
  @type interface :: %{
          type: String.t(),
          mac: String.t(),
          model: String.t(),
          source: String.t(),
          target: String.t()
        }

  @doc "Disks (hard disks, CD-ROMs, floppies) and network interfaces of the domain XML."
  @spec parse(String.t() | nil) ::
          {:ok, %{disks: [disk()], interfaces: [interface()]}} | {:error, :invalid_xml}
  def parse(xml) when is_binary(xml) do
    if String.contains?(xml, ["<!DOCTYPE", "<!ENTITY"]) do
      {:error, :invalid_xml}
    else
      scan(xml)
    end
  end

  def parse(_xml), do: {:error, :invalid_xml}

  defp scan(xml) do
    {doc, _rest} = :xmerl_scan.string(String.to_charlist(xml), quiet: true)

    {:ok,
     %{
       disks: doc |> nodes(~c"/domain/devices/disk") |> Enum.map(&disk/1),
       interfaces: doc |> nodes(~c"/domain/devices/interface") |> Enum.map(&interface/1)
     }}
  catch
    _kind, _reason -> {:error, :invalid_xml}
  end

  defp disk(el) do
    type = text(el, ~c"@type")

    %{
      device: text(el, ~c"@device", "disk"),
      target: text(el, ~c"target/@dev"),
      bus: text(el, ~c"target/@bus"),
      format: text(el, ~c"driver/@type"),
      source: disk_source(el, type),
      readonly?: nodes(el, ~c"readonly") != []
    }
  end

  # What the disk points at depends on the disk type.
  defp disk_source(el, "file"), do: text(el, ~c"source/@file")
  defp disk_source(el, "block"), do: text(el, ~c"source/@dev")
  defp disk_source(el, "dir"), do: text(el, ~c"source/@dir")

  defp disk_source(el, "volume"),
    do: text(el, ~c"source/@pool") <> "/" <> text(el, ~c"source/@volume")

  defp disk_source(el, "network") do
    protocol = text(el, ~c"source/@protocol")
    name = text(el, ~c"source/@name")
    if protocol == "", do: name, else: protocol <> "://" <> name
  end

  defp disk_source(_el, _type), do: ""

  defp interface(el) do
    type = text(el, ~c"@type")

    %{
      type: type,
      mac: text(el, ~c"mac/@address"),
      model: text(el, ~c"model/@type"),
      source: interface_source(el, type),
      target: text(el, ~c"target/@dev")
    }
  end

  defp interface_source(el, "network"), do: text(el, ~c"source/@network")
  defp interface_source(el, "bridge"), do: text(el, ~c"source/@bridge")
  defp interface_source(el, "direct"), do: text(el, ~c"source/@dev")
  defp interface_source(_el, _type), do: ""

  defp nodes(el, path), do: :xmerl_xpath.string(path, el)

  defp text(el, path, default \\ "") do
    case :xmerl_xpath.string(~c"string(" ++ path ++ ~c")", el) do
      {:xmlObj, :string, []} -> default
      {:xmlObj, :string, value} -> List.to_string(value)
      _ -> default
    end
  end
end
