defmodule SvmmWeb.API.VolumeController do
  use SvmmWeb.API.Controller

  alias Svmm.Agents.PoolVolumes

  @doc "The volumes of a pool as last listed (null `reported_at`: never), with their age."
  def index(conn, %{"agent_id" => agent_id, "pool" => pool}) do
    with :ok <- authorize(conn, :read),
         {:ok, _connection} <- pool_of(conn, agent_id, pool) do
      case PoolVolumes.get(agent_id, pool) do
        nil -> json(conn, %{pool: pool, reported_at: nil, truncated: false, volumes: []})
        report -> json(conn, Serializer.volumes(pool, report))
      end
    end
  end

  @doc "Asks the agent to list the pool again; read the answer from `index` afterwards."
  def refresh(conn, %{"agent_id" => agent_id, "pool" => pool}) do
    conn = audit(conn, "volume.list", "#{agent_id}/#{pool}")

    with :ok <- authorize(conn, :operate),
         {:ok, _connection} <- pool_of(conn, agent_id, pool),
         {:ok, sent} <- SvmmScheduler.submit(:list_volumes, %{agent_id: agent_id, pool: pool}) do
      accepted(conn, sent)
    end
  end

  @doc "Deletes a volume. The agent refuses one a VM uses; see the command result."
  def delete(conn, %{"agent_id" => agent_id, "pool" => pool, "name" => name}) do
    conn = audit(conn, "volume.delete", "#{agent_id}/#{pool}/#{name}")

    with :ok <- authorize(conn, :manage),
         {:ok, _connection} <- pool_of(conn, agent_id, pool),
         {:ok, sent} <-
           SvmmScheduler.submit(:delete_volume, %{agent_id: agent_id, pool: pool, name: name}) do
      accepted(conn, sent)
    end
  end

  defp pool_of(conn, agent_id, pool) do
    with {:ok, connection} <- fetch_connection(conn, agent_id),
         true <- Enum.any?(connection.resources.pools, &(&1.name == pool)) do
      {:ok, connection}
    else
      _ -> {:error, :not_found}
    end
  end
end
