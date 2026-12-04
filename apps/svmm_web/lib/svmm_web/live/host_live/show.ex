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

  # The features that depend on what the host can do, with their label.
  @gates [
    uefi: "UEFI firmware",
    tpm: "Virtual TPM",
    spice: "SPICE graphics",
    vnc: "VNC graphics",
    snapshots: "Snapshots",
    external_snapshots: "External snapshots",
    shared_directories: "Shared directories",
    pxe: "Network boot (PXE)",
    add_disk: "Adding disks"
  ]

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :gates, @gates)

    ~H"""
    <Layouts.app flash={@flash} current_user={@current_user} active={:hosts}>
      <.link navigate={~p"/hosts"} class="text-sm text-base-content/60 hover:underline">
        &larr; Hosts
      </.link>

      <div class={["mt-2", !@host.alive? && "opacity-80"]}>
        <.page_header title={Format.host_name(@host)} subtitle={@host.uuid}>
          <:actions>
            <.link
              :if={@host.alive?}
              navigate={~p"/vms/new?host=#{@host.uuid}"}
              id="create-vm-link"
              class="rounded-md border border-primary px-3 py-1.5 text-sm text-primary hover:bg-primary/10"
            >
              Create VM
            </.link>
            <.alive_badge alive={@host.alive?} />
          </:actions>
        </.page_header>
      </div>

      <p
        :if={@host.limited_visibility?}
        id="session-only"
        class="mb-4 rounded-lg border border-warning/40 bg-warning/10 px-4 py-2 text-sm"
      >
        This host is only reachable through a session (unprivileged) libvirt connection. It sees just
        one user's VMs and offers no graphical console, network boot or system networks. Install the
        agent with a system connection (qemu:///system) for the full picture.
      </p>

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

      <section class="mt-8" aria-labelledby="guest-title">
        <h2
          id="guest-title"
          class="mb-2 text-sm font-semibold uppercase tracking-wide text-base-content/60"
        >
          What VMs can use here
        </h2>
        <.empty_state
          :if={@host.capabilities[:domain] == nil}
          id="guest-empty"
          message="This host has not reported what its guests can use (older agent, or libvirt could not say). Features are offered and the agent refuses what it cannot do."
        />
        <div :if={@host.capabilities[:domain]} class="space-y-3">
          <dl
            id="guest-caps"
            class="divide-y divide-base-300 rounded-xl border border-base-300 text-sm"
          >
            <div class="flex justify-between px-4 py-2">
              <dt class="text-base-content/60">Architecture / machine</dt>
              <dd id="guest-arch">
                {@host.capabilities.domain.arch} / {present(@host.capabilities.domain.machine)}
              </dd>
            </div>
            <div class="flex justify-between px-4 py-2">
              <dt class="text-base-content/60">Max vCPUs of this machine type</dt>
              <dd id="guest-max-vcpus">
                {present(positive(@host.capabilities.domain.max_vcpus))}
              </dd>
            </div>
            <div class="flex justify-between px-4 py-2">
              <dt class="text-base-content/60">Disk buses</dt>
              <dd id="guest-buses">{names(@host.capabilities.domain.disk_bus_types)}</dd>
            </div>
            <div class="flex justify-between px-4 py-2">
              <dt class="text-base-content/60">Host CPU model</dt>
              <dd id="guest-cpu-model">{present(@host.capabilities.domain.cpu_host_model)}</dd>
            </div>
            <div class="flex justify-between px-4 py-2">
              <dt class="text-base-content/60">CPU models</dt>
              <dd id="guest-cpu-models">{length(@host.capabilities.domain.cpu_models)}</dd>
            </div>
          </dl>
        </div>
        <ul id="feature-gates" class="mt-3 grid gap-2 text-sm sm:grid-cols-2">
          <li
            :for={{feature, label} <- @gates}
            id={"gate-#{feature}"}
            data-answer={gate(@host, feature)}
            class="flex items-start justify-between gap-3 rounded-lg border border-base-300 px-3 py-2"
          >
            <span>{label}</span>
            <span
              class={[
                "text-xs font-medium",
                gate(@host, feature) == :yes && "text-success",
                gate(@host, feature) == :no && "text-warning",
                gate(@host, feature) == :unknown && "text-base-content/50"
              ]}
              title={if gate(@host, feature) == :no, do: Svmm.Capabilities.reason(feature)}
            >
              {gate_text(gate(@host, feature))}
            </span>
          </li>
        </ul>
      </section>

      <section
        :for={conn <- reporting(@host)}
        class="mt-8"
        id={"resources-#{conn.agent_id}"}
        aria-label="Networks and storage"
      >
        <h2 class="mb-2 flex items-center gap-2 text-sm font-semibold uppercase tracking-wide text-base-content/60">
          Virtual networks
          <.connection_badge
            :if={length(reporting(@host)) > 1}
            type={conn.connection_type}
            user={conn.user}
          />
        </h2>
        <.networks_table id={"networks-#{conn.agent_id}"} networks={conn.resources.networks} />

        <h2 class="mb-2 mt-6 flex items-center gap-2 text-sm font-semibold uppercase tracking-wide text-base-content/60">
          Storage pools
          <.connection_badge
            :if={length(reporting(@host)) > 1}
            type={conn.connection_type}
            user={conn.user}
          />
        </h2>
        <.pools_table id={"pools-#{conn.agent_id}"} pools={conn.resources.pools} />
        <p class="mt-1 text-xs text-base-content/50">
          Reported {Format.ago(conn.resources.reported_at, @now)}.
        </p>
      </section>

      <p
        :if={reporting(@host) == []}
        id="resources-empty"
        class="mt-8 text-sm text-base-content/60"
      >
        This host has not reported its virtual networks and storage pools yet.
      </p>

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

  defp gate(host, feature),
    do: Svmm.Capabilities.gate(host.capabilities, feature, connection_type(host))

  # The most capable connection of the host decides (a system one beats a session one).
  defp connection_type(%{connections: connections}) do
    if Enum.any?(connections, &(&1.connection_type == :system)), do: :system, else: :session
  end

  defp gate_text(:yes), do: "available"
  defp gate_text(:no), do: "not available"
  defp gate_text(:unknown), do: "unknown"

  # The connections that reported networks and pools, the system one first: it sees
  # the whole machine, a session one only its user's share.
  defp reporting(host) do
    host.connections
    |> Enum.filter(& &1.resources)
    |> Enum.sort_by(&{&1.connection_type != :system, &1.agent_id})
  end

  defp present(value) when value in [nil, ""], do: "unknown"
  defp present(value), do: value

  defp positive(n) when is_integer(n) and n > 0, do: n
  defp positive(_), do: nil

  defp names(values) when values in [nil, []], do: "none"
  defp names(values), do: Enum.join(values, ", ")
end
