defmodule SvmmWeb.API.NetworkController do
  use SvmmWeb.API.Controller

  @modes %{"nat" => :nat, "isolated" => :isolated, "bridge" => :bridge}
  @ops %{
    "start" => :start,
    "stop" => :stop,
    "delete" => :delete,
    "autostart_on" => :autostart_on,
    "autostart_off" => :autostart_off
  }

  @doc """
  Defines a virtual network on a connection: `{"name", "mode": "nat"|"isolated"|"bridge",
  "bridge", "address" (CIDR), "dhcp", "autostart", "start"}`. Answers 202 with the command.
  """
  def create(conn, %{"agent_id" => agent_id} = params) do
    conn = audit(conn, "network.create", "#{agent_id}/#{params["name"]}", %{mode: params["mode"]})

    with :ok <- authorize(conn, :manage),
         {:ok, connection} <- fetch_connection(conn, agent_id),
         :ok <- system_only(connection),
         {:ok, mode} <- lookup(@modes, params["mode"], :mode),
         {:ok, sent} <-
           SvmmScheduler.submit(:create_network, %{
             agent_id: agent_id,
             name: params["name"],
             mode: mode,
             bridge: params["bridge"] || "",
             address: params["address"] || "",
             dhcp: params["dhcp"] == true,
             autostart: params["autostart"] == true,
             start: params["start"] == true
           }) do
      accepted(conn, sent)
    end
  end

  @doc """
  Starts, stops or deletes a network, or sets its autostart: `op` is one of `start`, `stop`,
  `delete`, `autostart_on`, `autostart_off`. The agent refuses to delete an active network.
  """
  def run(conn, %{"agent_id" => agent_id, "network" => network, "op" => op}) do
    conn = audit(conn, "network.#{op}", "#{agent_id}/#{network}")

    with :ok <- authorize(conn, :manage),
         {:ok, connection} <- fetch_connection(conn, agent_id),
         true <-
           Enum.any?(connection.resources.networks, &(&1.name == network)) || {:error, :not_found},
         {:ok, op} <- lookup(@ops, op, :op),
         {:ok, sent} <-
           SvmmScheduler.submit(:network_action, %{agent_id: agent_id, name: network, op: op}) do
      accepted(conn, sent)
    end
  end

  # A user session of libvirt cannot create bridges: virtual networks need the system connection.
  defp system_only(%{connection_type: :system}), do: :ok

  defp system_only(_connection),
    do: {:error, {:invalid, %{agent_id: "virtual networks need a system connection"}}}

  defp lookup(table, key, field) do
    case Map.fetch(table, key) do
      {:ok, _} = ok -> ok
      :error -> {:error, {:invalid, %{field => "one of " <> Enum.join(Map.keys(table), ", ")}}}
    end
  end
end
