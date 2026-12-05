defmodule SvmmWeb.API.MeController do
  use SvmmWeb.API.Controller

  @doc "Who the token says you are and what that allows."
  def show(conn, _params) do
    p = principal(conn)

    json(conn, %{
      user: %{
        username: p.username,
        role: p.role,
        clusters: p.clusters,
        via: p.via,
        token_id: p.token_id
      }
    })
  end
end
