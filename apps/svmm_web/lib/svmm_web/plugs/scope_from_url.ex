defmodule SvmmWeb.Plugs.ScopeFromUrl do
  @moduledoc """
  A host or VM page that is opened by its URL (a link, a bookmark, a typed address) belongs to
  the cluster the host or VM is in. When another cluster is picked in the header, the pick is
  dropped, as if "All clusters" had been chosen, so the page, the banner and the tree agree.

  It runs before the page is rendered, because only a plug can change the session: the pick of
  the LiveView and of the pages after it comes from there. A page of the picked cluster, a host
  or VM that does not exist, and every other page leave the pick as it is.
  """
  import Plug.Conn

  alias Svmm.Inventory
  alias SvmmWeb.UserAuth

  @spec init(term()) :: term()
  def init(opts), do: opts

  @spec call(Plug.Conn.t(), term()) :: Plug.Conn.t()
  def call(conn, _opts) do
    key = UserAuth.cluster_key()

    with picked when is_binary(picked) <- get_session(conn, key),
         %{cluster_id: cluster_id} <- target(conn),
         true <- cluster_id != picked do
      delete_session(conn, key)
    else
      _ -> conn
    end
  end

  # The host or VM the page is about, from the route.
  defp target(%Plug.Conn{path_params: %{"agent_id" => agent_id, "uuid" => uuid}}),
    do: Inventory.get_vm(agent_id, uuid)

  defp target(%Plug.Conn{path_params: %{"uuid" => uuid}, request_path: "/hosts/" <> _}),
    do: Inventory.get_host(uuid)

  defp target(_conn), do: nil
end
