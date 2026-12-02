defmodule SvmmWeb.HostLive.Show do
  @moduledoc "One host: hardware, connections, VMs and cluster assignment."
  use SvmmWeb, :live_view

  alias Svmm.Inventory
  alias SvmmWeb.Format

  @impl true
  def mount(%{"uuid" => uuid}, _session, socket) do
    case Inventory.get_host(uuid) do
      nil ->
        {:ok, socket |> put_flash(:error, "Host not found") |> push_navigate(to: ~p"/hosts")}

      _host ->
        {:ok, socket |> assign(:uuid, uuid) |> assign(:page_title, "Host") |> load()}
    end
  end

  @impl true
  def handle_info(:reload, socket), do: {:noreply, load(socket)}

  @impl true
  def handle_event("assign", %{"cluster_id" => cluster_id}, socket) do
    cluster_id = if cluster_id == "", do: nil, else: cluster_id

    case Inventory.assign_host(socket.assigns.uuid, cluster_id) do
      :ok -> {:noreply, socket |> put_flash(:info, "Cluster updated") |> load()}
      {:error, _} -> {:noreply, put_flash(socket, :error, "Could not assign the host")}
    end
  end

  defp load(socket) do
    now = DateTime.utc_now()

    case Inventory.get_host(socket.assigns.uuid, now) do
      nil ->
        socket

      host ->
        vms = Enum.filter(Inventory.list_vms(now), &(&1.host_uuid == host.uuid))

        socket
        |> assign(:now, now)
        |> assign(:host, host)
        |> assign(:vms, vms)
        |> assign(:clusters, Inventory.list_clusters())
        |> assign(:page_title, Format.host_name(host))
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_user={@current_user} active={:hosts}>
      <.link navigate={~p"/hosts"} class="text-sm text-base-content/60 hover:underline">
        &larr; Hosts
      </.link>

      <div class={["mt-2", !@host.alive? && "opacity-80"]}>
        <.page_header title={Format.host_name(@host)} subtitle={@host.uuid}>
          <:actions><.alive_badge alive={@host.alive?} /></:actions>
        </.page_header>
      </div>

      <section class="grid gap-6 lg:grid-cols-2">
        <div>
          <h2 class="mb-2 text-sm font-semibold uppercase tracking-wide text-base-content/60">
            Hardware
          </h2>
          <dl class="divide-y divide-base-300 rounded-xl border border-base-300 text-sm" id="hardware">
            <div class="flex justify-between px-4 py-2">
              <dt class="text-base-content/60">Operating system</dt>
              <dd>{os_label(@host.os)}</dd>
            </div>
            <div class="flex justify-between px-4 py-2">
              <dt class="text-base-content/60">CPU</dt>
              <dd>{@host.cpu_model} &middot; {@host.cpu_count} CPUs</dd>
            </div>
            <div class="flex justify-between px-4 py-2">
              <dt class="text-base-content/60">Memory</dt>
              <dd>{Format.bytes(@host.memory_bytes)}</dd>
            </div>
            <div class="flex justify-between px-4 py-2">
              <dt class="text-base-content/60">Last seen</dt>
              <dd>{Format.ago(@host.last_seen, @now)}</dd>
            </div>
            <div class="flex items-center justify-between px-4 py-2">
              <dt class="text-base-content/60">Cluster</dt>
              <dd>
                <form id="assign-form" phx-change="assign">
                  <select
                    name="cluster_id"
                    id="assign-cluster"
                    class="rounded-md border border-base-300 bg-base-100 px-2 py-1 text-sm"
                  >
                    <option value="" selected={@host.cluster_id == nil}>Unassigned</option>
                    <option :for={c <- @clusters} value={c.id} selected={@host.cluster_id == c.id}>
                      {c.name}
                    </option>
                  </select>
                </form>
              </dd>
            </div>
          </dl>
        </div>

        <div>
          <h2 class="mb-2 text-sm font-semibold uppercase tracking-wide text-base-content/60">
            Connections
          </h2>
          <div class="overflow-x-auto rounded-xl border border-base-300">
            <table class="w-full text-sm" id="connections">
              <thead class="bg-base-200/60 text-left text-xs uppercase text-base-content/60">
                <tr>
                  <th class="px-4 py-2">Agent</th>
                  <th class="px-4 py-2">Type</th>
                  <th class="px-4 py-2">State</th>
                  <th class="px-4 py-2">Last seen</th>
                </tr>
              </thead>
              <tbody class="divide-y divide-base-300">
                <tr :for={conn <- @host.connections} id={"conn-#{conn.agent_id}"}>
                  <td class="px-4 py-2 font-mono text-xs">
                    {conn.agent_id}
                    <div class="text-base-content/50">v{conn.agent_version}</div>
                  </td>
                  <td class="px-4 py-2">
                    <.connection_badge type={conn.connection_type} user={conn.user} />
                    <div :if={conn.connection_type == :session} class="text-xs text-warning">
                      limited visibility
                    </div>
                    <div :if={conn.libvirt_status == :unavailable} class="text-xs text-warning">
                      libvirt unavailable<span :if={conn.libvirt_error != ""}>: {conn.libvirt_error}</span>
                    </div>
                  </td>
                  <td class="px-4 py-2"><.alive_badge alive={conn.alive?} /></td>
                  <td class="px-4 py-2 text-base-content/70">{Format.ago(conn.last_seen, @now)}</td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>
      </section>

      <section class="mt-8" aria-labelledby="capabilities-title">
        <h2
          id="capabilities-title"
          class="mb-2 text-sm font-semibold uppercase tracking-wide text-base-content/60"
        >
          Capabilities
        </h2>
        <.empty_state
          :if={@host.capabilities == %{}}
          id="capabilities-empty"
          message="This host has not reported its capabilities (older agent)."
        />
        <dl
          :if={@host.capabilities != %{}}
          id="capabilities"
          class="divide-y divide-base-300 rounded-xl border border-base-300 text-sm"
        >
          <div class="flex justify-between px-4 py-2">
            <dt class="text-base-content/60">Hypervisor</dt>
            <dd id="cap-hypervisor">
              {present(@host.capabilities[:hypervisor_type])} {@host.capabilities[:hypervisor_version]}
            </dd>
          </div>
          <div class="flex justify-between px-4 py-2">
            <dt class="text-base-content/60">libvirt</dt>
            <dd id="cap-libvirt">{present(@host.capabilities[:libvirt_version])}</dd>
          </div>
          <div class="flex justify-between px-4 py-2">
            <dt class="text-base-content/60">Hardware virtualization</dt>
            <dd id="cap-hardware-virt">
              <span :if={@host.capabilities[:hardware_virtualization]} class="text-success">
                available (KVM)
              </span>
              <span :if={!@host.capabilities[:hardware_virtualization]} class="text-warning">
                not available, guests are emulated and slow
              </span>
            </dd>
          </div>
          <div class="flex justify-between px-4 py-2">
            <dt class="text-base-content/60">Max vCPUs per VM</dt>
            <dd id="cap-max-vcpus">{present(positive(@host.capabilities[:max_vcpus]))}</dd>
          </div>
          <div class="flex justify-between px-4 py-2">
            <dt class="text-base-content/60">Guest architectures</dt>
            <dd id="cap-archs">{names(@host.capabilities[:guest_architectures])}</dd>
          </div>
          <div class="flex justify-between px-4 py-2">
            <dt class="text-base-content/60">Tools found</dt>
            <dd id="cap-tools">{names(@host.capabilities[:available_tools])}</dd>
          </div>
        </dl>
      </section>

      <section class="mt-8">
        <h2 class="mb-2 text-sm font-semibold uppercase tracking-wide text-base-content/60">
          Network interfaces
        </h2>
        <.empty_state
          :if={@host.nics == []}
          id="nics-empty"
          message="No network interfaces reported."
        />
        <div :if={@host.nics != []} class="overflow-x-auto rounded-xl border border-base-300">
          <table class="w-full text-sm" id="nics">
            <thead class="bg-base-200/60 text-left text-xs uppercase text-base-content/60">
              <tr>
                <th class="px-4 py-2">Name</th>
                <th class="px-4 py-2">MAC</th>
                <th class="px-4 py-2">Link</th>
                <th class="px-4 py-2">Addresses</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-base-300">
              <tr :for={nic <- @host.nics} id={"nic-#{nic.name}"}>
                <td class="px-4 py-2 font-mono">{nic.name}</td>
                <td class="px-4 py-2 font-mono text-xs">{nic.mac}</td>
                <td class="px-4 py-2">{if nic.link_up, do: "up", else: "down"}</td>
                <td class="px-4 py-2 font-mono text-xs">{Enum.join(nic.addresses, ", ")}</td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>

      <section class="mt-8">
        <h2 class="mb-2 text-sm font-semibold uppercase tracking-wide text-base-content/60">
          VMs on this host ({length(@vms)})
        </h2>
        <.empty_state :if={@vms == []} id="host-vms-empty" message="No VMs on this host." />
        <div :if={@vms != []} class="overflow-x-auto rounded-xl border border-base-300">
          <table class="w-full text-sm" id="host-vms">
            <thead class="bg-base-200/60 text-left text-xs uppercase text-base-content/60">
              <tr>
                <th class="px-4 py-2">Name</th>
                <th class="px-4 py-2">State</th>
                <th class="px-4 py-2">Connection</th>
                <th class="px-4 py-2 text-right">vCPU</th>
                <th class="px-4 py-2 text-right">Memory</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-base-300">
              <tr :for={vm <- @vms} id={"vm-#{vm.agent_id}-#{vm.uuid}"}>
                <td class="px-4 py-2">
                  <.link
                    navigate={~p"/vms/#{vm.agent_id}/#{vm.uuid}"}
                    class="font-medium hover:underline"
                  >
                    {vm.name}
                  </.link>
                </td>
                <td class="px-4 py-2"><.state_badge state={vm.effective_state} /></td>
                <td class="px-4 py-2"><.connection_badge type={vm.connection_type} /></td>
                <td class="px-4 py-2 text-right tabular-nums">{vm.vcpus}</td>
                <td class="px-4 py-2 text-right tabular-nums">{Format.bytes(vm.memory_bytes)}</td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>
    </Layouts.app>
    """
  end

  defp os_label(os) when map_size(os) == 0, do: "-"

  defp os_label(os) do
    [Map.get(os, :version), Map.get(os, :kernel)]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" · kernel ")
    |> case do
      "" -> Map.get(os, :name, "-")
      label -> label
    end
  end

  defp present(value) when value in [nil, ""], do: "unknown"
  defp present(value), do: value

  defp positive(n) when is_integer(n) and n > 0, do: n
  defp positive(_), do: nil

  defp names(values) when values in [nil, []], do: "none"
  defp names(values), do: Enum.join(values, ", ")
end
