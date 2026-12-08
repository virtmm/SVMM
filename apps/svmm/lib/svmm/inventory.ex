defmodule Svmm.Inventory do
  @moduledoc """
  Read model for the UI: the persistent topology (`Svmm.Topology`) combined with
  runtime information (`Svmm.Agents.Registry` for liveness, `Svmm.Agents.VmStates`
  for power state).

  It stores nothing itself. After a restart the topology is complete at once, but
  every connection reads as offline and every VM state as unknown until the
  agents report again.

  Cluster management is delegated to `Svmm.Topology`.
  """

  alias Svmm.Agents.{HostResources, Liveness, Registry, VmStates, VmUsage}
  alias Svmm.Topology

  @type host_view :: map()
  @type vm_view :: map()

  defdelegate create_cluster(name), to: Topology
  defdelegate rename_cluster(id, name), to: Topology
  defdelegate delete_cluster(id), to: Topology
  defdelegate get_cluster(id), to: Topology
  defdelegate list_clusters(), to: Topology
  defdelegate assign_host(host_uuid, cluster_id), to: Topology

  @spec list_hosts(DateTime.t()) :: [host_view()]
  def list_hosts(now \\ DateTime.utc_now()) do
    ctx = context(now)
    Enum.map(Topology.list_hosts(), &host_view(&1, ctx))
  end

  @spec get_host(String.t(), DateTime.t()) :: host_view() | nil
  def get_host(uuid, now \\ DateTime.utc_now()) do
    case Topology.get_host(uuid) do
      nil -> nil
      host -> host_view(host, context(now))
    end
  end

  @spec list_vms(DateTime.t()) :: [vm_view()]
  def list_vms(now \\ DateTime.utc_now()) do
    ctx = context(now)

    Topology.list_vms()
    |> Enum.map(&vm_view(&1, ctx))
    |> Enum.sort_by(&{String.downcase(&1.name), &1.uuid})
  end

  @spec get_vm(String.t(), String.t(), DateTime.t()) :: vm_view() | nil
  def get_vm(agent_id, uuid, now \\ DateTime.utc_now()) do
    case Topology.get_vm(agent_id, uuid) do
      nil -> nil
      vm -> vm_view(vm, context(now))
    end
  end

  @doc """
  Adopts an external VM: from now on SVMM manages it. The VM must be on a host of a cluster,
  since the policies are per cluster. `{:error, :not_found | :no_cluster | :already_managed}`.
  """
  @spec adopt_vm(String.t(), String.t(), String.t() | nil) ::
          :ok | {:error, :not_found | :no_cluster | :already_managed}
  def adopt_vm(agent_id, uuid, by \\ nil) do
    case get_vm(agent_id, uuid) do
      nil -> {:error, :not_found}
      %{origin: :managed} -> {:error, :already_managed}
      %{cluster_id: nil} -> {:error, :no_cluster}
      vm -> Svmm.Workloads.mark(vm.uuid, :adopted, agent_id: agent_id, by: by)
    end
  end

  @doc "Adopts every external VM of a cluster. Answers how many."
  @spec adopt_cluster(String.t(), String.t() | nil) :: {:ok, non_neg_integer()}
  def adopt_cluster(cluster_id, by \\ nil) do
    vms = for %{cluster_id: ^cluster_id, origin: :external} = vm <- list_vms(), do: vm
    for vm <- vms, do: Svmm.Workloads.mark(vm.uuid, :adopted, agent_id: vm.agent_id, by: by)
    {:ok, length(vms)}
  end

  @doc """
  Every agent connection with its liveness, host name and libvirt status.
  With `host: :none` only the connections that have no host (libvirt never worked).
  """
  @spec list_connections(keyword(), DateTime.t()) :: [map()]
  def list_connections(opts \\ [], now \\ DateTime.utc_now()) do
    ctx = context(now)

    ctx.connections
    |> Enum.map(&connection_view(&1, ctx))
    |> then(fn conns ->
      if opts[:host] == :none, do: Enum.filter(conns, &is_nil(&1.host_uuid)), else: conns
    end)
    |> Enum.sort_by(& &1.agent_id)
  end

  @doc "The cluster of the host an agent connection belongs to, or `nil`."
  @spec cluster_of_agent(String.t()) :: String.t() | nil
  def cluster_of_agent(agent_id) do
    with %{host_uuid: host_uuid} when is_binary(host_uuid) <- Topology.get_connection(agent_id),
         %{cluster_id: cluster_id} <- Topology.get_host(host_uuid) do
      cluster_id
    else
      _ -> nil
    end
  end

  @doc "The capabilities the host of an agent connection reported, or `nil`."
  @spec capabilities_of_agent(String.t()) :: map() | nil
  def capabilities_of_agent(agent_id) do
    with %{host_uuid: host_uuid} when is_binary(host_uuid) <- Topology.get_connection(agent_id),
         %{capabilities: caps} when is_map(caps) <- Topology.get_host(host_uuid) do
      caps
    else
      _ -> nil
    end
  end

  @doc "One row per cluster plus Unassigned, with host, alive-host and VM counts."
  @spec cluster_summaries(DateTime.t()) :: [map()]
  def cluster_summaries(now \\ DateTime.utc_now()) do
    alive_by_host = list_hosts(now) |> Map.new(&{&1.uuid, &1.alive?})

    for entry <- Topology.report().clusters do
      %{
        id: entry.id,
        name: entry.name,
        hosts: entry.host_count,
        alive_hosts: Enum.count(entry.hosts, &Map.get(alive_by_host, &1.uuid, false)),
        vms: entry.vm_count
      }
    end
  end

  @spec counts(DateTime.t()) :: map()
  def counts(now \\ DateTime.utc_now()) do
    hosts = list_hosts(now)
    vms = list_vms(now)

    connections = list_connections([], now)

    %{
      clusters: length(list_clusters()),
      connections: length(connections),
      alive_connections: Enum.count(connections, & &1.alive?),
      libvirt_down: Enum.count(connections, &(&1.libvirt_status == :unavailable)),
      hosts: length(hosts),
      alive_hosts: Enum.count(hosts, & &1.alive?),
      vms: length(vms),
      vms_by_state: Enum.frequencies_by(vms, & &1.effective_state)
    }
  end

  # --- View building ---

  defp context(now) do
    %{
      now: now,
      clusters: Map.new(Topology.list_clusters(), &{&1.id, &1}),
      hosts: Map.new(Topology.list_hosts(), &{&1.uuid, &1}),
      connections: Topology.list_connections(),
      last_seen: registry_last_seen(),
      vm_counts: Enum.frequencies_by(Topology.list_vms(), & &1.agent_id),
      workloads: Svmm.Workloads.all()
    }
  end

  defp host_view(host, ctx) do
    connections =
      ctx.connections
      |> Enum.filter(&(&1.host_uuid == host.uuid))
      |> Enum.map(&connection_view(&1, ctx))
      |> Enum.sort_by(& &1.agent_id)

    last_seen = connections |> Enum.map(& &1.last_seen) |> Enum.reject(&is_nil/1) |> latest()

    Map.merge(host, %{
      cluster_name: cluster_name(host.cluster_id, ctx),
      connections: connections,
      alive?: Enum.any?(connections, & &1.alive?),
      last_seen: last_seen,
      limited_visibility?:
        connections != [] and Enum.all?(connections, &(&1.connection_type == :session)),
      vm_count: connections |> Enum.map(&Map.get(ctx.vm_counts, &1.agent_id, 0)) |> Enum.sum()
    })
  end

  defp connection_view(conn, ctx) do
    last_seen = Map.get(ctx.last_seen, conn.agent_id)

    conn
    |> Map.put_new(:libvirt_status, :ok)
    |> Map.put_new(:libvirt_error, "")
    |> Map.put(:last_seen, last_seen)
    |> Map.put(:resources, HostResources.get(conn.agent_id))
    |> Map.put(:alive?, Liveness.alive?(last_seen, ctx.now))
  end

  defp vm_view(vm, ctx) do
    conn = Enum.find(ctx.connections, &(&1.agent_id == vm.agent_id))
    host = conn && Map.get(ctx.hosts, conn.host_uuid)
    alive? = conn != nil and connection_view(conn, ctx).alive?
    cluster_id = host && host.cluster_id
    state = VmStates.get(vm.agent_id, vm.uuid)

    Map.merge(vm, %{
      state: state,
      host_uuid: host && host.uuid,
      host_name: host && display_name(host),
      cluster_id: cluster_id,
      cluster_name: cluster_name(cluster_id, ctx),
      connection_type: conn && conn.connection_type,
      alive?: alive?,
      usage:
        if(alive? and state in [:running, :blocked],
          do: VmUsage.get(vm.agent_id, vm.uuid, ctx.now)
        ),
      effective_state: if(alive?, do: state, else: :unknown_host_offline)
    })
    |> put_origin(ctx)
  end

  # `origin`: `:managed` or `:external` (see `Svmm.Workloads`); `origin_source` says why.
  defp put_origin(vm, ctx) do
    case Svmm.Workloads.origin(vm.uuid, vm.xml, ctx.workloads) do
      {:managed, source} -> Map.merge(vm, %{origin: :managed, origin_source: source})
      :external -> Map.merge(vm, %{origin: :external, origin_source: nil})
    end
  end

  defp display_name(%{hostname: name}) when name not in [nil, ""], do: name
  defp display_name(%{uuid: uuid}), do: uuid

  defp cluster_name(nil, _ctx), do: "Unassigned"

  defp cluster_name(id, ctx) do
    case Map.get(ctx.clusters, id) do
      nil -> "Unassigned"
      cluster -> cluster.name
    end
  end

  defp latest([]), do: nil
  defp latest(dates), do: Enum.max(dates, DateTime)

  defp registry_last_seen do
    Map.new(Registry.list_agents(), &{&1.agent_id, &1.last_seen})
  catch
    :exit, _ -> %{}
  end
end
