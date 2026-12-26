defmodule SvmmWeb.ScopeController do
  @moduledoc """
  Keeps the cluster the user picked in the header. The pick lives in the session, so the
  dead render and the LiveView both see it (`SvmmWeb.UserAuth`, `SvmmWeb.Scope.new/2`) and
  every page narrows to it. A cluster the user may not see is ignored.
  """
  use SvmmWeb, :controller

  alias SvmmWeb.UserAuth

  @doc "Picks a cluster (`cluster` is its id), then goes back to `return_to`."
  def update(conn, %{"cluster" => id} = params) do
    scope = SvmmWeb.Scope.new(conn.assigns.current_user, id)

    conn =
      case scope.cluster_id do
        nil -> delete_session(conn, UserAuth.cluster_key())
        id -> put_session(conn, UserAuth.cluster_key(), id)
      end

    redirect(conn, to: return_path(params))
  end

  def update(conn, params), do: delete(conn, params)

  @doc "Back to all clusters."
  def delete(conn, params) do
    conn
    |> delete_session(UserAuth.cluster_key())
    |> redirect(to: return_path(params))
  end

  # Only a path of this server: `//host` and `/\host` would leave it.
  defp return_path(%{"return_to" => "/" <> rest = path}) do
    if String.starts_with?(rest, ["/", "\\"]), do: ~p"/", else: path
  end

  defp return_path(_params), do: ~p"/"
end
