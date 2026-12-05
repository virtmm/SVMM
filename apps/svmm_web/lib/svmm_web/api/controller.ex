defmodule SvmmWeb.API.Controller do
  @moduledoc "Common setup of the REST API controllers."

  defmacro __using__(_opts) do
    quote do
      use Phoenix.Controller, formats: [:json]

      import Plug.Conn
      import SvmmWeb.API, except: [error: 4, error: 5]

      alias SvmmWeb.API.Serializer

      action_fallback SvmmWeb.API.FallbackController

      # The command was sent; its result comes later, see GET /api/v1/commands/:id.
      defp accepted(conn, %{id: id, agent_id: agent_id}) do
        conn
        |> put_status(202)
        |> json(%{command: %{id: id, agent_id: agent_id, url: "/api/v1/commands/#{id}"}})
      end
    end
  end
end
