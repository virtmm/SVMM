defmodule SvmmWeb.ClusterLive.Show do
  @moduledoc """
  One cluster: do its hosts agree on networks and storage? Shows the findings of
  `Svmm.ClusterCheck`, worst first, so a VM that cannot start or move somewhere is seen here
  rather than when it fails.
  """
  use SvmmWeb, :live_view

  alias Svmm.{ClusterCheck, Inventory}
  alias Svmm.Auth.Policy

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    case Inventory.get_cluster(id) do
      %{} = cluster ->
        if Policy.sees_cluster?(socket.assigns.principal, id) do
          {:ok, socket |> assign(cluster: cluster, page_title: cluster.name) |> load()}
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

  defp load(socket) do
    id = socket.assigns.cluster.id
    findings = ClusterCheck.for_cluster(id)
    hosts = Map.new(Inventory.list_hosts(), &{&1.uuid, &1})

    assign(socket, findings: findings, host_names: host_names(hosts))
  end

  defp host_names(hosts),
    do: Map.new(hosts, fn {uuid, h} -> {uuid, h.hostname |> blank_to(uuid)} end)

  defp blank_to(value, default) when value in [nil, ""], do: default
  defp blank_to(value, _default), do: value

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
    </Layouts.app>
    """
  end
end
