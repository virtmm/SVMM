defmodule SvmmWeb.API.HostController do
  use SvmmWeb.API.Controller

  alias Svmm.Inventory

  def index(conn, _params) do
    with :ok <- authorize(conn, :read) do
      hosts = Inventory.list_hosts() |> visible(conn, & &1.cluster_id)
      json(conn, %{hosts: Enum.map(hosts, &Serializer.host/1)})
    end
  end

  def show(conn, %{"uuid" => uuid}) do
    with :ok <- authorize(conn, :read),
         {:ok, host} <- fetch_host(conn, uuid) do
      json(conn, %{host: Serializer.host(host)})
    end
  end

  @doc "Moves a host into a cluster (`cluster_id` null: Unassigned)."
  def assign(conn, %{"uuid" => uuid} = params) do
    cluster_id = params["cluster_id"]
    conn = audit(conn, "host.assign", uuid, %{cluster_id: cluster_id})

    with :ok <- authorize(conn, :admin),
         :ok <- Inventory.assign_host(uuid, cluster_id) |> map_error() do
      json(conn, %{host: Serializer.host(Inventory.get_host(uuid))})
    end
  end

  defp map_error({:error, :host_not_found}), do: {:error, :not_found}
  defp map_error({:error, :cluster_not_found}), do: {:error, {:invalid, %{cluster_id: "unknown"}}}
  defp map_error(other), do: other
end
