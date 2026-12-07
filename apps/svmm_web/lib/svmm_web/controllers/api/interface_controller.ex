defmodule SvmmWeb.API.InterfaceController do
  use SvmmWeb.API.Controller

  @doc "The network interfaces of a VM, read from its XML."
  def index(conn, %{"agent_id" => agent_id, "uuid" => uuid}) do
    with :ok <- authorize(conn, :view),
         {:ok, vm} <- fetch_vm(conn, agent_id, uuid),
         {:ok, %{interfaces: interfaces}} <- Svmm.VmDevices.parse(vm.xml) do
      json(conn, %{interfaces: interfaces})
    else
      {:error, :invalid_xml} -> {:error, {:invalid, %{xml: "the VM's XML could not be read"}}}
      other -> other
    end
  end

  @doc """
  Adds an interface: `{"type": "network"|"bridge"|"user", "source", "model", "mac"}`. Without a
  `mac` one is generated. Applied to the running VM and the saved definition. Answers 202.
  """
  def create(conn, %{"agent_id" => agent_id, "uuid" => uuid} = params) do
    change(conn, agent_id, uuid, "vm.nic_add", %{op: :add, mac: params["mac"] || ""}, params)
  end

  @doc """
  Edits an interface of the saved definition (`type`, `source`, `model`, and `new_mac` for a
  VM that is shut off). A running VM sees the change at its next start.
  """
  def update(conn, %{"agent_id" => agent_id, "uuid" => uuid, "mac" => mac} = params) do
    change(
      conn,
      agent_id,
      uuid,
      "vm.nic_edit",
      %{op: :edit, mac: mac, new_mac: params["new_mac"] || ""},
      params,
      mac
    )
  end

  @doc "Removes an interface."
  def delete(conn, %{"agent_id" => agent_id, "uuid" => uuid, "mac" => mac}) do
    change(conn, agent_id, uuid, "vm.nic_remove", %{op: :remove, mac: mac}, %{}, mac)
  end

  @doc "Plugs or unplugs the cable: `{\"up\": true | false}`."
  def link(conn, %{"agent_id" => agent_id, "uuid" => uuid, "mac" => mac} = params) do
    case params["up"] do
      up when is_boolean(up) ->
        op = %{op: :set_link, mac: mac, link_up: up}

        change(
          conn,
          agent_id,
          uuid,
          if(up, do: "vm.nic_plug", else: "vm.nic_unplug"),
          op,
          %{},
          mac
        )

      _ ->
        {:error, {:invalid, %{up: "true or false"}}}
    end
  end

  defp change(conn, agent_id, uuid, action, op, params, mac \\ nil) do
    conn = audit(conn, action, uuid, %{mac: op[:mac]})

    with :ok <- authorize(conn, :operate),
         {:ok, vm} <- fetch_vm(conn, agent_id, uuid),
         :ok <- known_nic(vm, mac),
         :ok <- source_exists(agent_id, params),
         {:ok, sent} <-
           SvmmScheduler.submit(
             :change_interface,
             Map.merge(
               %{
                 agent_id: agent_id,
                 vm_uuid: uuid,
                 type: params["type"] || "",
                 source: params["source"] || "",
                 model: params["model"] || ""
               },
               op
             )
           ) do
      accepted(conn, sent)
    end
  end

  # The network or bridge must exist on the host, when the host has said what it has.
  defp source_exists(agent_id, params) do
    case Svmm.NicSources.check(
           Svmm.NicSources.for_agent(agent_id),
           params["type"] || "",
           params["source"] || ""
         ) do
      :ok -> :ok
      {:error, message} -> {:error, {:invalid, %{source: message}}}
    end
  end

  # An existing NIC must be one of the VM's.
  defp known_nic(_vm, nil), do: :ok

  defp known_nic(vm, mac) do
    case Svmm.VmDevices.parse(vm.xml) do
      {:ok, %{interfaces: nics}} ->
        if Enum.any?(nics, &(&1.mac == mac)), do: :ok, else: {:error, :not_found}

      _ ->
        {:error, :not_found}
    end
  end
end
