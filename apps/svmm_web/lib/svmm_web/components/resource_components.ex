defmodule SvmmWeb.ResourceComponents do
  @moduledoc """
  Tables for what a libvirt connection offers (virtual networks, storage pools) and for
  what a VM has attached (disks, network interfaces).
  """
  use Phoenix.Component

  import SvmmWeb.InventoryComponents, only: [empty_state: 1, usage_bar: 1]

  alias SvmmWeb.Format

  attr :id, :string, required: true
  attr :networks, :list, required: true

  def networks_table(assigns) do
    ~H"""
    <.empty_state :if={@networks == []} id={"#{@id}-empty"} message="No virtual networks." />
    <div :if={@networks != []} class="overflow-x-auto rounded-xl border border-base-300">
      <table class="w-full text-sm" id={@id}>
        <thead class="bg-base-200/60 text-left text-xs uppercase text-base-content/60">
          <tr>
            <th class="px-4 py-2">Name</th>
            <th class="px-4 py-2">State</th>
            <th class="px-4 py-2">Mode</th>
            <th class="px-4 py-2">Bridge</th>
            <th class="px-4 py-2">Address</th>
            <th class="px-4 py-2">DHCP</th>
          </tr>
        </thead>
        <tbody class="divide-y divide-base-300">
          <tr :for={net <- @networks} id={"#{@id}-#{net.name}"}>
            <td class="px-4 py-2 font-medium">{net.name}</td>
            <td class="px-4 py-2"><.active_badge active={net.active} autostart={net.autostart} /></td>
            <td class="px-4 py-2">{blank(net.forward_mode, "isolated")}</td>
            <td class="px-4 py-2 font-mono text-xs">{blank(net.bridge)}</td>
            <td class="px-4 py-2 font-mono text-xs">{blank(net.address)}</td>
            <td class="px-4 py-2">{if net.dhcp, do: "yes", else: "no"}</td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :pools, :list, required: true

  def pools_table(assigns) do
    ~H"""
    <.empty_state :if={@pools == []} id={"#{@id}-empty"} message="No storage pools." />
    <div :if={@pools != []} class="overflow-x-auto rounded-xl border border-base-300">
      <table class="w-full text-sm" id={@id}>
        <thead class="bg-base-200/60 text-left text-xs uppercase text-base-content/60">
          <tr>
            <th class="px-4 py-2">Name</th>
            <th class="px-4 py-2">State</th>
            <th class="px-4 py-2">Type</th>
            <th class="px-4 py-2">Path</th>
            <th class="px-4 py-2">Used</th>
            <th class="px-4 py-2 text-right">Volumes</th>
          </tr>
        </thead>
        <tbody class="divide-y divide-base-300">
          <tr :for={pool <- @pools} id={"#{@id}-#{pool.name}"}>
            <td class="px-4 py-2 font-medium">{pool.name}</td>
            <td class="px-4 py-2">
              <.active_badge active={pool.active} autostart={pool.autostart} />
            </td>
            <td class="px-4 py-2">{blank(pool.type)}</td>
            <td class="px-4 py-2 font-mono text-xs">{blank(pool.path)}</td>
            <td class="px-4 py-2">
              <.usage_bar
                :if={pool.active and pool.capacity_bytes > 0}
                id={"#{@id}-#{pool.name}-used"}
                label=""
                percent={100 * pool.allocation_bytes / pool.capacity_bytes}
                detail={"#{Format.bytes(pool.allocation_bytes)} of #{Format.bytes(pool.capacity_bytes)}"}
              />
              <span :if={!pool.active or pool.capacity_bytes == 0} class="text-base-content/50">-</span>
            </td>
            <td class="px-4 py-2 text-right tabular-nums">
              {if pool.active, do: pool.volume_count, else: "-"}
            </td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :disks, :list, required: true

  def disks_table(assigns) do
    ~H"""
    <.empty_state :if={@disks == []} id={"#{@id}-empty"} message="No disks." />
    <div :if={@disks != []} class="overflow-x-auto rounded-xl border border-base-300">
      <table class="w-full text-sm" id={@id}>
        <thead class="bg-base-200/60 text-left text-xs uppercase text-base-content/60">
          <tr>
            <th class="px-4 py-2">Target</th>
            <th class="px-4 py-2">Device</th>
            <th class="px-4 py-2">Bus</th>
            <th class="px-4 py-2">Format</th>
            <th class="px-4 py-2">Source</th>
          </tr>
        </thead>
        <tbody class="divide-y divide-base-300">
          <tr :for={disk <- @disks} id={"#{@id}-#{disk.target}"}>
            <td class="px-4 py-2 font-mono text-xs">{blank(disk.target)}</td>
            <td class="px-4 py-2">
              {disk.device}<span :if={disk.readonly?} class="text-base-content/50"> (read-only)</span>
            </td>
            <td class="px-4 py-2">{blank(disk.bus)}</td>
            <td class="px-4 py-2">{blank(disk.format)}</td>
            <td class="px-4 py-2 font-mono text-xs break-all">{blank(disk.source, "empty")}</td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :interfaces, :list, required: true

  def interfaces_table(assigns) do
    ~H"""
    <.empty_state :if={@interfaces == []} id={"#{@id}-empty"} message="No network interfaces." />
    <div :if={@interfaces != []} class="overflow-x-auto rounded-xl border border-base-300">
      <table class="w-full text-sm" id={@id}>
        <thead class="bg-base-200/60 text-left text-xs uppercase text-base-content/60">
          <tr>
            <th class="px-4 py-2">Type</th>
            <th class="px-4 py-2">Connected to</th>
            <th class="px-4 py-2">Model</th>
            <th class="px-4 py-2">MAC</th>
            <th class="px-4 py-2">Host device</th>
          </tr>
        </thead>
        <tbody class="divide-y divide-base-300">
          <tr :for={{nic, i} <- Enum.with_index(@interfaces)} id={"#{@id}-#{i}"}>
            <td class="px-4 py-2">{nic.type}</td>
            <td class="px-4 py-2">{blank(nic.source)}</td>
            <td class="px-4 py-2">{blank(nic.model)}</td>
            <td class="px-4 py-2 font-mono text-xs">{blank(nic.mac)}</td>
            <td class="px-4 py-2 font-mono text-xs">{blank(nic.target)}</td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end

  attr :active, :boolean, required: true
  attr :autostart, :boolean, default: false

  defp active_badge(assigns) do
    ~H"""
    <span class={[
      "text-xs font-medium",
      if(@active, do: "text-success", else: "text-base-content/50")
    ]}>
      {if @active, do: "active", else: "inactive"}
    </span>
    <span :if={@autostart} class="ml-1 text-xs text-base-content/50">autostart</span>
    """
  end

  defp blank(value, default \\ "-")
  defp blank(value, default) when value in [nil, ""], do: default
  defp blank(value, _default), do: value
end
