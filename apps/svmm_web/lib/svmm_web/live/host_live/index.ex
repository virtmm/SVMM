defmodule SvmmWeb.HostLive.Index do
  @moduledoc "All hosts with liveness, connection types and capacity."
  use SvmmWeb, :live_view

  alias Svmm.Inventory
  alias Svmm.Inventory.Query
  alias SvmmWeb.Format

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Hosts")
     |> assign(:filters, Query.host_filters(%{}))
     |> assign(:clusters, Inventory.list_clusters())
     |> assign(:now, DateTime.utc_now())
     |> assign(:total, 0)
     |> assign(:shown, 0)
     |> stream_configure(:hosts, dom_id: &"host-#{&1.uuid}")
     |> stream(:hosts, [])}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply, socket |> assign(:filters, Query.host_filters(params)) |> load()}
  end

  @impl true
  def handle_info(:reload, socket), do: {:noreply, load(socket)}

  @impl true
  def handle_event("filter", %{"filters" => filters}, socket) do
    {:noreply, push_patch(socket, to: ~p"/hosts?#{reject_blank(filters)}")}
  end

  defp reject_blank(map), do: map |> Enum.reject(fn {_k, v} -> v in [nil, ""] end) |> Map.new()

  defp load(socket) do
    now = DateTime.utc_now()
    all = Inventory.list_hosts(now)

    hosts = Query.hosts(all, socket.assigns.filters)

    socket
    |> assign(:now, now)
    |> assign(:clusters, Inventory.list_clusters())
    |> assign(:total, length(all))
    |> assign(:shown, length(hosts))
    |> stream(:hosts, hosts, reset: true)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_user={@current_user} active={:hosts}>
      <.page_header
        title="Hosts"
        subtitle={"#{@shown} of #{@total} hosts. A host is alive when an agent has been heard from recently."}
      />

      <form id="host-filters" phx-change="filter" class="mb-4 flex flex-wrap items-end gap-3">
        <div>
          <label for="f_q" class="block text-xs font-medium text-base-content/60">Search</label>
          <input
            type="search"
            id="f_q"
            name="filters[q]"
            value={@filters["q"]}
            placeholder="Name or UUID"
            phx-debounce="300"
            class="mt-1 rounded-lg border border-base-300 bg-base-100 px-3 py-1.5 text-sm"
          />
        </div>
        <div>
          <label for="f_cluster" class="block text-xs font-medium text-base-content/60">Cluster</label>
          <select
            id="f_cluster"
            name="filters[cluster]"
            class="mt-1 rounded-lg border border-base-300 bg-base-100 px-3 py-1.5 text-sm"
          >
            <option value="" selected={@filters["cluster"] == ""}>All</option>
            <option value="unassigned" selected={@filters["cluster"] == "unassigned"}>
              Unassigned
            </option>
            <option :for={c <- @clusters} value={c.id} selected={@filters["cluster"] == c.id}>
              {c.name}
            </option>
          </select>
        </div>
        <div>
          <label for="f_state" class="block text-xs font-medium text-base-content/60">State</label>
          <select
            id="f_state"
            name="filters[state]"
            class="mt-1 rounded-lg border border-base-300 bg-base-100 px-3 py-1.5 text-sm"
          >
            <option value="" selected={@filters["state"] == ""}>All</option>
            <option value="alive" selected={@filters["state"] == "alive"}>Alive</option>
            <option value="offline" selected={@filters["state"] == "offline"}>Offline</option>
          </select>
        </div>
      </form>

      <.empty_state
        :if={@total == 0}
        id="hosts-empty"
        message="No hosts yet. Hosts appear when an agent connects and registers."
      />
      <.empty_state
        :if={@total > 0 and @shown == 0}
        id="hosts-no-match"
        message="No host matches these filters."
      />

      <div :if={@shown > 0} class="overflow-x-auto rounded-xl border border-base-300">
        <table class="w-full text-sm" id="hosts-table">
          <thead class="bg-base-200/60 text-left text-xs uppercase text-base-content/60">
            <tr>
              <th class="px-4 py-2">Host</th>
              <th class="px-4 py-2">Cluster</th>
              <th class="px-4 py-2">Connections</th>
              <th class="px-4 py-2">State</th>
              <th class="px-4 py-2">Last seen</th>
              <th class="px-4 py-2 text-right">CPUs</th>
              <th class="px-4 py-2 text-right">Memory</th>
              <th class="px-4 py-2 text-right">VMs</th>
            </tr>
          </thead>
          <tbody id="hosts" phx-update="stream" class="divide-y divide-base-300">
            <tr
              :for={{dom_id, host} <- @streams.hosts}
              id={dom_id}
              class={["hover:bg-base-200/40", !host.alive? && "opacity-60"]}
            >
              <td class="px-4 py-2">
                <.link navigate={~p"/hosts/#{host.uuid}"} class="font-medium hover:underline">
                  {Format.host_name(host)}
                </.link>
                <div class="font-mono text-xs text-base-content/50">{host.uuid}</div>
              </td>
              <td class="px-4 py-2">{host.cluster_name}</td>
              <td class="px-4 py-2">
                <span class="flex flex-wrap gap-1">
                  <.connection_badge
                    :for={conn <- host.connections}
                    type={conn.connection_type}
                    user={conn.user}
                  />
                </span>
                <span :if={host.limited_visibility?} class="text-xs text-warning">
                  limited visibility
                </span>
              </td>
              <td class="px-4 py-2"><.alive_badge alive={host.alive?} /></td>
              <td class="px-4 py-2 text-base-content/70">{Format.ago(host.last_seen, @now)}</td>
              <td class="px-4 py-2 text-right tabular-nums">{host.cpu_count}</td>
              <td class="px-4 py-2 text-right tabular-nums">{Format.bytes(host.memory_bytes)}</td>
              <td class="px-4 py-2 text-right tabular-nums">{host.vm_count}</td>
            </tr>
          </tbody>
        </table>
      </div>
    </Layouts.app>
    """
  end
end
