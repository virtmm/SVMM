defmodule SvmmWeb.API do
  @moduledoc """
  Helpers shared by the REST API (`/api/v1`): JSON errors, permission checks, scoping to the
  clusters of the caller, and the audit annotation of a request.

  Errors are `{"error": {"code": "...", "message": "..."}}`; `SvmmWeb.API.FallbackController`
  turns the `{:error, reason}` a controller returns into one.
  """
  import Plug.Conn

  alias Svmm.Auth.Policy
  alias Svmm.Inventory

  @doc "The authenticated caller."
  @spec principal(Plug.Conn.t()) :: Policy.principal()
  def principal(conn), do: conn.assigns.principal

  @doc "`:ok` when the caller's role allows `permission`, else `{:error, :forbidden}`."
  @spec authorize(Plug.Conn.t(), atom()) :: :ok | {:error, :forbidden}
  def authorize(conn, permission),
    do: if(Policy.allowed?(principal(conn), permission), do: :ok, else: {:error, :forbidden})

  @doc """
  Marks what the request does for the audit trail: an `action` such as `"vm.delete"`, the
  `target` and safe `detail` values (never secrets or whole XML documents).

  The mark is kept in the process dictionary, not in the conn: a controller that returns
  `{:error, reason}` hands the fallback the conn it started with, and a refused request is
  the one that matters most to audit. `SvmmWeb.API.AuditPlug` reads and clears it.
  """
  @spec audit(Plug.Conn.t(), String.t(), String.t() | nil, map()) :: Plug.Conn.t()
  def audit(conn, action, target \\ nil, detail \\ %{}) do
    Process.put(:svmm_audit, %{action: action, target: target, detail: detail})
    conn
  end

  @doc "A VM the caller may see, or `{:error, :not_found}` (also for one they may not see)."
  @spec fetch_vm(Plug.Conn.t(), String.t(), String.t()) :: {:ok, map()} | {:error, :not_found}
  def fetch_vm(conn, agent_id, uuid) do
    case Inventory.get_vm(agent_id, uuid) do
      %{cluster_id: cluster_id} = vm ->
        if Policy.sees_cluster?(principal(conn), cluster_id), do: {:ok, vm}, else: not_found()

      nil ->
        not_found()
    end
  end

  @doc """
  A volume or image format the host reported it cannot handle is refused as a 422 before the
  agent says so. Passes when the host did not report its formats.
  """
  @spec check_format(String.t(), String.t() | nil) :: :ok | {:error, {:invalid, map()}}
  def check_format(agent_id, format) do
    case Svmm.Capabilities.check_format(Inventory.capabilities_of_agent(agent_id), format) do
      :ok -> :ok
      {:error, message} -> {:error, {:invalid, %{format: message}}}
    end
  end

  @doc "A host the caller may see."
  @spec fetch_host(Plug.Conn.t(), String.t()) :: {:ok, map()} | {:error, :not_found}
  def fetch_host(conn, uuid) do
    case Inventory.get_host(uuid) do
      %{cluster_id: cluster_id} = host ->
        if Policy.sees_cluster?(principal(conn), cluster_id), do: {:ok, host}, else: not_found()

      nil ->
        not_found()
    end
  end

  @doc "An agent connection of a host the caller may see."
  @spec fetch_connection(Plug.Conn.t(), String.t()) :: {:ok, map()} | {:error, :not_found}
  def fetch_connection(conn, agent_id) do
    if Policy.sees_cluster?(principal(conn), Inventory.cluster_of_agent(agent_id)) and
         Enum.any?(Inventory.list_connections(), &(&1.agent_id == agent_id)) do
      {:ok, Enum.find(Inventory.list_connections(), &(&1.agent_id == agent_id))}
    else
      not_found()
    end
  end

  @doc "Keeps what the caller may see, by the cluster id `fun` finds in each item."
  @spec visible([map()], Plug.Conn.t(), (map() -> String.t() | nil)) :: [map()]
  def visible(items, conn, fun),
    do: Enum.filter(items, &Policy.sees_cluster?(principal(conn), fun.(&1)))

  defp not_found, do: {:error, :not_found}

  @doc "Sends a JSON error."
  @spec error(Plug.Conn.t(), pos_integer(), String.t(), String.t(), map()) :: Plug.Conn.t()
  def error(conn, status, code, message, extra \\ %{}) do
    body = %{error: Map.merge(%{code: code, message: message}, extra)}

    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(body))
    |> halt()
  end
end
