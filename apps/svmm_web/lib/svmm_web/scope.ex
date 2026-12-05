defmodule SvmmWeb.Scope do
  @moduledoc """
  What a logged-in user sees: the inventory narrowed to the clusters their principal may see
  (`Svmm.Auth.Policy.sees_cluster?/2`). Admins see everything; a viewer or power user only the
  clusters an admin gave them. A host, VM or agent connection that belongs to no cluster is
  seen by admins only.

  The LiveViews read the inventory through here, so a page never has to remember to filter.
  """
  alias Svmm.Auth.Policy
  alias Svmm.Inventory

  @type principal :: Policy.principal()

  @doc "The clusters (or cluster summaries) the principal sees."
  @spec clusters([map()], principal()) :: [map()]
  def clusters(list, principal), do: Enum.filter(list, &Policy.sees_cluster?(principal, &1.id))

  @doc "The hosts of the principal's clusters."
  @spec hosts([map()], principal()) :: [map()]
  def hosts(list, principal),
    do: Enum.filter(list, &Policy.sees_cluster?(principal, &1.cluster_id))

  @doc "The VMs of the principal's clusters."
  @spec vms([map()], principal()) :: [map()]
  def vms(list, principal), do: Enum.filter(list, &Policy.sees_cluster?(principal, &1.cluster_id))

  @doc "A host or VM the principal may see, else `nil` (also for one that does not exist)."
  @spec one(map() | nil, principal()) :: map() | nil
  def one(nil, _principal), do: nil

  def one(%{cluster_id: cluster_id} = item, principal),
    do: if(Policy.sees_cluster?(principal, cluster_id), do: item)

  @doc """
  The agent connections of the hosts the principal sees (pass the already scoped `scoped_hosts` to
  save listing them again). A connection without a host (libvirt
  never worked) belongs to no cluster, so only admins see it.
  """
  @spec connections([map()], principal(), [map()] | nil) :: [map()]
  def connections(list, principal, scoped_hosts \\ nil)
  def connections(list, %{clusters: :all}, _scoped_hosts), do: list

  def connections(list, principal, scoped_hosts) do
    visible = (scoped_hosts || hosts_of(principal)) |> MapSet.new(& &1.uuid)
    Enum.filter(list, &(&1.host_uuid != nil and MapSet.member?(visible, &1.host_uuid)))
  end

  defp hosts_of(principal), do: Inventory.list_hosts() |> hosts(principal)

  @doc """
  What the overview shows, read once: the hosts, VMs and connections the principal sees and
  the numbers counted over them.
  """
  @spec snapshot(principal(), DateTime.t()) :: %{
          hosts: [map()],
          connections: [map()],
          counts: map()
        }
  def snapshot(principal, now \\ DateTime.utc_now()) do
    hosts = Inventory.list_hosts(now) |> hosts(principal)
    vms = Inventory.list_vms(now) |> vms(principal)
    connections = Inventory.list_connections([], now) |> connections(principal, hosts)

    counts = %{
      clusters: length(clusters(Inventory.list_clusters(), principal)),
      connections: length(connections),
      alive_connections: Enum.count(connections, & &1.alive?),
      libvirt_down: Enum.count(connections, &(&1.libvirt_status == :unavailable)),
      hosts: length(hosts),
      alive_hosts: Enum.count(hosts, & &1.alive?),
      vms: length(vms),
      vms_by_state: Enum.frequencies_by(vms, & &1.effective_state)
    }

    %{hosts: hosts, connections: connections, counts: counts}
  end
end
