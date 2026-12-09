defmodule SvmmWeb.API.ServerController do
  use SvmmWeb.API.Controller

  alias Svmm.{Inventory, Server}

  @doc """
  The state of the SVMM server, as the Server page shows it: the Erlang nodes and their role,
  agents connected and registered, health, uptime and version, plus the counts of the inventory
  and of the topology.
  """
  def show(conn, _params) do
    with :ok <- authorize(conn, :admin) do
      json(conn, %{
        server: Server.Status.snapshot(),
        counts: Inventory.counts(),
        topology: Svmm.Topology.report().totals
      })
    end
  end
end
