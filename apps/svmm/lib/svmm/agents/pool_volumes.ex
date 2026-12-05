defmodule Svmm.Agents.PoolVolumes do
  @moduledoc """
  Runtime layer: the volumes of a storage pool, as the agent last reported them, in memory only.

  Volumes are not part of the periodic report: they can be many and change with every VM, so the
  UI asks for one pool when someone opens it (`:list_volumes`) and the agent answers with a
  report that replaces what was known of that pool. The report carries the time it was made, so a
  page can show how old it is and offer a refresh. Kept per connection and pool.
  """

  @table __MODULE__

  @type volume :: %{
          name: String.t(),
          path: String.t(),
          format: String.t(),
          capacity_bytes: non_neg_integer(),
          allocation_bytes: non_neg_integer()
        }
  @type t :: %{volumes: [volume()], truncated: boolean(), reported_at: DateTime.t()}

  @doc "Stores a report: `%{pool: name, volumes: [volume()], truncated: boolean()}`."
  @spec put(String.t(), map(), DateTime.t()) :: :ok
  def put(agent_id, %{pool: pool, volumes: volumes} = report, now \\ DateTime.utc_now()) do
    entry = %{volumes: volumes, truncated: Map.get(report, :truncated, false), reported_at: now}
    :ets.insert(@table, {{agent_id, pool}, entry})
    :ok
  end

  @doc "The last report of one pool of a connection, or `nil`."
  @spec get(String.t(), String.t()) :: t() | nil
  def get(agent_id, pool) do
    case :ets.lookup(@table, {agent_id, pool}) do
      [{_key, entry}] -> entry
      [] -> nil
    end
  rescue
    ArgumentError -> nil
  end

  @doc "Forgets the volumes of every pool of a connection."
  @spec delete(String.t()) :: :ok
  def delete(agent_id) do
    :ets.match_delete(@table, {{agent_id, :_}, :_})
    :ok
  rescue
    ArgumentError -> :ok
  end
end
