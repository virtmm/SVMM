defmodule SvmmWeb.API.AuditController do
  use SvmmWeb.API.Controller

  @outcomes %{"ok" => :ok, "error" => :error, "denied" => :denied}

  @doc "The audit trail, newest first. Filters: `actor`, `action` (prefix), `outcome`, `limit`."
  def index(conn, params) do
    with :ok <- authorize(conn, :admin) do
      opts =
        [
          actor: params["actor"],
          action: params["action"],
          outcome: Map.get(@outcomes, params["outcome"]),
          limit: limit(params["limit"])
        ]
        |> Enum.reject(fn {_k, v} -> is_nil(v) end)

      json(conn, %{entries: Enum.map(Svmm.Audit.list(opts), &Serializer.audit/1)})
    end
  end

  defp limit(value) do
    case Integer.parse(to_string(value)) do
      {n, ""} when n > 0 -> min(n, 1000)
      _ -> 100
    end
  end
end
