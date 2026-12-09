defmodule SvmmWeb.ClusterLive.Show do
  @moduledoc """
  One cluster: do its hosts agree on networks and storage? Shows the findings of
  `Svmm.ClusterCheck`, worst first, so a VM that cannot start or move somewhere is seen here
  rather than when it fails.
  """
  use SvmmWeb, :live_view

  alias Svmm.{ClusterCheck, Inventory}
  alias Svmm.Auth.Policy
  alias SvmmWeb.Format

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    case Inventory.get_cluster(id) do
      %{} = cluster ->
        if Policy.sees_cluster?(socket.assigns.principal, id) do
          {:ok,
           socket
           |> assign(cluster: cluster, page_title: cluster.name)
           |> assign(:operate?, Policy.allowed?(socket.assigns.principal, :operate))
           |> load()}
        else
          {:ok, not_found(socket)}
        end

      _ ->
        {:ok, not_found(socket)}
    end
  end

  defp not_found(socket) do
    socket
    |> put_flash(:error, "That cluster does not exist.")
    |> push_navigate(to: ~p"/clusters")
  end

  @impl true
  def handle_info(:reload, socket), do: {:noreply, load(socket)}

  @impl true
  def handle_event("adopt_all", _params, socket) do
    {:ok, n} =
      Inventory.adopt_cluster(socket.assigns.cluster.id, socket.assigns.current_user.username)

    {:noreply, socket |> put_flash(:info, "#{n} VMs adopted.") |> load()}
  end

  defp load(socket) do
    id = socket.assigns.cluster.id
    findings = ClusterCheck.for_cluster(id)
    hosts = Map.new(Inventory.list_hosts(), &{&1.uuid, &1})

    externals =
      Enum.count(Inventory.list_vms(), &(&1.cluster_id == id and &1.origin == :external))

    assign(socket,
      findings: findings,
      externals: externals,
      resources: Svmm.ClusterResources.for_cluster(id),
      host_names: host_names(hosts)
    )
  end

  defp host_names(hosts),
    do: Map.new(hosts, fn {uuid, h} -> {uuid, h.hostname |> blank_to(uuid)} end)

  defp blank_to(value, default) when value in [nil, ""], do: default
  defp blank_to(value, _default), do: value

  defp dom_id(name), do: String.replace(name, ~r/[^A-Za-z0-9_-]/, "_")

  defp pool_space(%{capacity_bytes: cap, available_bytes: avail})
       when is_number(cap) and cap > 0 and is_number(avail),
       do: "#{Format.bytes(avail)} free of #{Format.bytes(cap)}"

  defp pool_space(_pool), do: ""

  defp count(findings, severity), do: Enum.count(findings, &(&1.severity == severity))

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_user={@current_user} active={:clusters}>
      <.link navigate={~p"/clusters"} class="text-sm text-base-content/60 hover:underline">
        &larr; Clusters
      </.link>
      <.page_header
        title={@cluster.name}
        subtitle="Do the hosts of this cluster agree on their networks and storage? A VM can only start or move where what it uses exists."
      />

      <p
        :if={@cluster.id == Svmm.Topology.default_cluster_id()}
        id="default-cluster-note"
        class="mb-4 rounded-lg border border-base-300 bg-base-200/60 px-4 py-2 text-sm"
      >
        This is where hosts wait until they are sorted into a cluster. It has no cluster features:
        no checks, no automatic placement and no migration. Create a VM here by choosing its host.
      </p>

      <div
        :if={@externals > 0}
        id="externals"
        class="mb-4 flex flex-wrap items-center gap-3 rounded-lg border border-warning/40 bg-warning/10 px-4 py-2 text-sm"
      >
        <span>
          {@externals} VM(s) of this cluster were not made by SVMM.
          <.link
            navigate={~p"/vms?filters[cluster]=#{@cluster.id}&filters[origin]=external"}
            class="underline"
          >
            Show them
          </.link>
        </span>
        <button
          :if={@operate?}
          type="button"
          id="adopt-all"
          phx-click="adopt_all"
          data-confirm="Adopt every external VM of this cluster? SVMM will manage them."
          class="rounded-md border border-primary/40 px-3 py-1 text-primary hover:bg-primary/10"
        >
          Adopt all
        </button>
      </div>

      <p id="checks-summary" class="mb-4 text-sm">
        <span class="font-medium text-error">{count(@findings, :error)} errors</span>
        &middot; <span class="font-medium text-warning">{count(@findings, :warning)} warnings</span>
        &middot; <span class="text-base-content/60">{count(@findings, :info)} notes</span>
      </p>

      <.empty_state
        :if={@findings == []}
        id="checks-ok"
        message="No problems found: the hosts that reported agree on their networks and storage."
      />

      <ul
        :if={@findings != []}
        id="checks"
        class="divide-y divide-base-300 rounded-xl border border-base-300 text-sm"
      >
        <li
          :for={{f, i} <- Enum.with_index(@findings)}
          id={"check-#{i}"}
          data-severity={f.severity}
          class="flex items-start gap-3 px-4 py-3"
        >
          <span class={[
            "mt-0.5 w-16 shrink-0 text-xs font-semibold uppercase",
            f.severity == :error && "text-error",
            f.severity == :warning && "text-warning",
            f.severity == :info && "text-base-content/50"
          ]}>
            {f.severity}
          </span>
          <div class="min-w-0">
            <p>{f.message}</p>
            <p :if={f.hosts != []} class="mt-1 text-xs text-base-content/60">
              <.link
                :for={uuid <- f.hosts}
                navigate={~p"/hosts/#{uuid}"}
                class="mr-3 hover:underline"
              >
                {@host_names[uuid] || uuid}
              </.link>
            </p>
          </div>
        </li>
      </ul>

      <section id="cluster-networks" class="mt-8" aria-labelledby="cluster-networks-title">
        <h2
          id="cluster-networks-title"
          class="mb-2 text-sm font-semibold uppercase tracking-wide text-base-content/60"
        >
          Networks
        </h2>
        <.empty_state
          :if={@resources.networks == []}
          id="cluster-networks-empty"
          message="No virtual networks reported."
        />
        <div
          :if={@resources.networks != []}
          class="overflow-x-auto rounded-xl border border-base-300"
        >
          <table class="w-full text-sm" id="cluster-networks-table">
            <thead class="bg-base-200/60 text-left text-xs uppercase text-base-content/60">
              <tr>
                <th class="px-4 py-2">Network</th>
                <th :for={h <- @resources.hosts} class="px-4 py-2">
                  <.link navigate={~p"/hosts/#{h.uuid}"} class="hover:underline">{h.name}</.link>
                </th>
              </tr>
            </thead>
            <tbody class="divide-y divide-base-300">
              <tr :for={n <- @resources.networks} id={"cluster-network-#{dom_id(n.name)}"}>
                <td class="px-4 py-2 font-medium">{n.name}</td>
                <td
                  :for={h <- @resources.hosts}
                  id={"cluster-network-#{dom_id(n.name)}-#{h.uuid}"}
                  class="px-4 py-2"
                >
                  <%= cond do %>
                    <% !h.reported? -> %>
                      <span class="text-base-content/40">not reported</span>
                    <% net = n.hosts[h.uuid] -> %>
                      <span class={[!net.active && "text-warning"]}>
                        {if net.active, do: "active", else: "inactive"}
                      </span>
                      <span class="block text-xs text-base-content/60">
                        {Enum.join(
                          Enum.reject([net.forward_mode, net.address], &(&1 in [nil, ""])),
                          " "
                        )}
                      </span>
                    <% true -> %>
                      <span class="text-error">missing</span>
                  <% end %>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>

      <section id="cluster-pools" class="mt-8" aria-labelledby="cluster-pools-title">
        <h2
          id="cluster-pools-title"
          class="mb-2 text-sm font-semibold uppercase tracking-wide text-base-content/60"
        >
          Storage pools
        </h2>
        <.empty_state
          :if={@resources.pools == []}
          id="cluster-pools-empty"
          message="No storage pools reported."
        />
        <div :if={@resources.pools != []} class="overflow-x-auto rounded-xl border border-base-300">
          <table class="w-full text-sm" id="cluster-pools-table">
            <thead class="bg-base-200/60 text-left text-xs uppercase text-base-content/60">
              <tr>
                <th class="px-4 py-2">Pool</th>
                <th :for={h <- @resources.hosts} class="px-4 py-2">
                  <.link navigate={~p"/hosts/#{h.uuid}"} class="hover:underline">{h.name}</.link>
                </th>
              </tr>
            </thead>
            <tbody class="divide-y divide-base-300">
              <tr :for={p <- @resources.pools} id={"cluster-pool-#{dom_id(p.name)}"}>
                <td class="px-4 py-2 font-medium">
                  {p.name}
                  <span :if={p.shared} class="ml-1 text-xs font-normal text-base-content/60">
                    shared
                  </span>
                </td>
                <td
                  :for={h <- @resources.hosts}
                  id={"cluster-pool-#{dom_id(p.name)}-#{h.uuid}"}
                  class="px-4 py-2"
                >
                  <%= cond do %>
                    <% !h.reported? -> %>
                      <span class="text-base-content/40">not reported</span>
                    <% pool = p.hosts[h.uuid] -> %>
                      <span class={[!pool.active && "text-warning"]}>
                        {if pool.active, do: pool.type, else: "#{pool.type}, inactive"}
                      </span>
                      <span class="block text-xs text-base-content/60">
                        {pool_space(pool)}
                      </span>
                    <% true -> %>
                      <span class="text-base-content/40">&ndash;</span>
                  <% end %>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>
    </Layouts.app>
    """
  end
end
