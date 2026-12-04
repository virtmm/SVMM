defmodule SvmmWeb.VmLive.XmlTemplate do
  @moduledoc """
  A starting point for the XML tab of the create form, made from what the Options tab
  holds. It is a template to edit, not what the agent builds: the agent still builds the
  XML of the Options tab itself. VNC listens on 127.0.0.1 only, which is what the console
  relay accepts.
  """

  @doc "Domain XML for the form `params` (string keys, as the form sends them)."
  @spec build(map()) :: String.t()
  def build(params) do
    name = text(params["name"], "new-vm")
    network = text(params["network"], "default")

    """
    <domain type="kvm">
      <name>#{esc(name)}</name>
      <memory unit="MiB">#{number(params["memory_mib"], 2048)}</memory>
      <vcpu>#{number(params["vcpus"], 2)}</vcpu>
      <os>
        <type arch="x86_64" machine="q35">hvm</type>
        <boot dev="hd"/>
        <boot dev="cdrom"/>
      </os>
      <features><acpi/><apic/></features>
      <cpu mode="host-passthrough"/>
      <devices>
    #{disk(params, name)}#{cdrom(params)}      <interface type="network">
          <source network="#{esc(network)}"/>
          <model type="virtio"/>
        </interface>
    #{console(params)}    </devices>
    </domain>
    """
  end

  defp disk(%{"disk_kind" => "none"}, _name), do: ""

  defp disk(params, name) do
    {path, type} =
      case params["disk_kind"] do
        "existing" ->
          {text(params["disk_path"], "/var/lib/libvirt/images/disk.qcow2"),
           disk_type(params["disk_path"])}

        "new_raw" ->
          {default_disk_path(params, name), "raw"}

        _ ->
          {default_disk_path(params, name), "qcow2"}
      end

    """
        <disk type="file" device="disk">
          <driver name="qemu" type="#{type}"/>
          <source file="#{esc(path)}"/>
          <target dev="vda" bus="virtio"/>
        </disk>
    """
  end

  defp default_disk_path(%{"disk_kind" => "new_raw"}, name),
    do: "/var/lib/libvirt/images/#{name}.img"

  defp default_disk_path(_params, name), do: "/var/lib/libvirt/images/#{name}.qcow2"

  @doc """
  The other direction: the form fields a domain XML states, merged over `params`. What the
  XML does not say leaves the field as it was; what the form has no field for stays in the
  XML only. `:error` when the XML does not parse.
  """
  @spec to_params(String.t(), map()) :: {:ok, map()} | :error
  def to_params(xml, params) do
    with {:ok, o} <- Svmm.VmDevices.overview(xml) do
      disk = Enum.find(o.disks, &(&1.device == "disk"))
      cdrom = Enum.find(o.disks, &(&1.device == "cdrom"))
      net = Enum.find(o.interfaces, &(&1.type == "network" and &1.source != ""))
      name = if o.name == "", do: params["name"], else: o.name

      updates =
        %{"name" => name, "vnc" => to_string(o.vnc?), "serial" => to_string(o.serial?)}
        |> put_positive("memory_mib", o.memory_mib)
        |> put_positive("vcpus", o.vcpus)
        |> Map.merge(disk_params(disk, params, text(name, "new-vm")))
        |> Map.merge(cdrom_params(cdrom, params))
        |> then(&if(net, do: Map.put(&1, "network", net.source), else: &1))

      {:ok, Map.merge(params, updates)}
    end
  end

  defp put_positive(map, _key, 0), do: map
  defp put_positive(map, key, n), do: Map.put(map, key, Integer.to_string(n))

  defp disk_params(nil, _params, _name), do: %{"disk_kind" => "none"}

  # A disk at the path the template would make for a new disk is still that new disk.
  defp disk_params(%{source: source}, params, name) do
    if params["disk_kind"] in ["new_qcow2", "new_raw"] and
         source == default_disk_path(params, name) do
      %{}
    else
      %{"disk_kind" => "existing", "disk_path" => source}
    end
  end

  defp cdrom_params(%{source: source}, _params) when source != "",
    do: %{"source_kind" => "iso", "source_path" => source}

  defp cdrom_params(_none, %{"source_kind" => "iso"}), do: %{"source_kind" => "none"}
  defp cdrom_params(_none, _params), do: %{}

  defp disk_type(path) do
    if String.ends_with?(text(path, ""), ".qcow2"), do: "qcow2", else: "raw"
  end

  defp cdrom(%{"source_kind" => "iso", "source_path" => path}) when path not in [nil, ""] do
    """
        <disk type="file" device="cdrom">
          <driver name="qemu" type="raw"/>
          <source file="#{esc(path)}"/>
          <target dev="sda" bus="sata"/>
          <readonly/>
        </disk>
    """
  end

  defp cdrom(_params), do: ""

  defp console(params) do
    vnc =
      if params["vnc"] == "true" do
        """
            <graphics type="vnc" autoport="yes" listen="127.0.0.1">
              <listen type="address" address="127.0.0.1"/>
            </graphics>
            <video><model type="virtio" heads="1" primary="yes"/></video>
            <input type="tablet" bus="usb"/>
        """
      else
        ""
      end

    serial =
      if params["serial"] == "true" do
        """
            <serial type="pty"><target port="0"/></serial>
            <console type="pty"><target type="serial" port="0"/></console>
        """
      else
        ""
      end

    vnc <> serial
  end

  defp number(value, default) do
    case Integer.parse(String.trim(value || "")) do
      {n, ""} when n > 0 -> n
      _ -> default
    end
  end

  defp text(value, default) do
    case String.trim(value || "") do
      "" -> default
      v -> v
    end
  end

  defp esc(value) do
    value
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> String.replace("\"", "&quot;")
  end
end
