defmodule SvmmWeb.API.TokenController do
  use SvmmWeb.API.Controller

  alias Svmm.Auth.{Policy, Tokens}

  @ranks %{"viewer" => 1, "power_user" => 2, "admin" => 3}

  @doc "Your tokens; with `all=true` and the admin role, everybody's. Secrets are never shown."
  def index(conn, params) do
    p = principal(conn)

    owner =
      if params["all"] == "true" and Policy.allowed?(p, :admin), do: :all, else: p.username

    json(conn, %{tokens: Enum.map(Tokens.list(owner), &Serializer.token/1)})
  end

  @doc """
  Creates a token for yourself: `name`, `role` (default `viewer`, never above your own) and
  `expires_in_days` (default 90, null for none). The secret is in this answer only.
  """
  def create(conn, params) do
    p = principal(conn)
    role = params["role"] || "viewer"
    days = Map.get(params, "expires_in_days", 90)
    conn = audit(conn, "token.create", p.username, %{name: params["name"], role: role})

    with :ok <- authorize(conn, :view),
         :ok <- role_within(p, role),
         {:ok, secret, record} <-
           Tokens.create(p.username, %{
             name: params["name"] || "",
             role: role,
             expires_in_days: days
           })
           |> invalid() do
      conn
      |> audit("token.create", p.username, %{id: record.id, name: record.name, role: role})
      |> put_status(201)
      |> json(%{token: Serializer.token(record), secret: secret})
    end
  end

  def delete(conn, %{"id" => id}) do
    p = principal(conn)
    conn = audit(conn, "token.revoke", id)

    with %{} = token <- Tokens.get(id) || {:error, :not_found},
         true <-
           (token.username == p.username or Policy.allowed?(p, :admin)) || {:error, :not_found} do
      Tokens.revoke(id)
      send_resp(conn, 204, "")
    end
  end

  defp role_within(%{role: mine}, wanted) do
    cond do
      not Map.has_key?(@ranks, wanted) ->
        {:error, {:invalid, %{role: "must be viewer, power_user or admin"}}}

      is_nil(mine) or @ranks[wanted] > @ranks[mine] ->
        {:error, :forbidden}

      true ->
        :ok
    end
  end

  defp invalid({:error, :invalid}),
    do:
      {:error,
       {:invalid, %{name: "is required", expires_in_days: "must be a number of days or null"}}}

  defp invalid(other), do: other
end
