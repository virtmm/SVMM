defmodule Svmm.NicSources do
  @moduledoc """
  What a VM's network interface can be attached to on its host: the virtual networks libvirt
  defines and the bridges the machine has, as the agent reported them.

  A host that has not reported yet (or a session connection, which reports nothing) is
  `:unknown`, and then nothing is refused: the agent still fails a bad source with its own error.
  """

  alias Svmm.Agents.HostResources

  @type t :: %{networks: [String.t()], bridges: [String.t()]}

  @doc "The networks and bridges of an agent connection, or `:unknown`."
  @spec for_agent(String.t()) :: t() | :unknown
  def for_agent(agent_id) do
    case HostResources.get(agent_id) do
      nil -> :unknown
      %{networks: [], interfaces: []} -> :unknown
      res -> from_resources(res)
    end
  end

  @doc false
  @spec from_resources(map()) :: t()
  def from_resources(res) do
    networks = Map.get(res, :networks, [])
    interfaces = Map.get(res, :interfaces, [])

    %{
      networks: networks |> Enum.map(& &1.name) |> Enum.uniq() |> Enum.sort(),
      bridges:
        (for(i <- interfaces, i.kind == "bridge", do: i.name) ++
           for(n <- networks, Map.get(n, :bridge, "") != "", do: n.bridge))
        |> Enum.uniq()
        |> Enum.sort()
    }
  end

  @doc """
  `:ok` when `source` exists for that interface `type` on the host, `{:error, message}` when the
  host reported its networks and it is not among them.
  """
  @spec check(t() | :unknown, String.t(), String.t()) :: :ok | {:error, String.t()}
  def check(:unknown, _type, _source), do: :ok
  def check(_sources, _type, ""), do: :ok

  def check(%{networks: networks}, "network", source),
    do: if(source in networks, do: :ok, else: {:error, "the host has no network #{source}"})

  def check(%{bridges: bridges}, "bridge", source),
    do: if(source in bridges, do: :ok, else: {:error, "the host has no bridge #{source}"})

  def check(_sources, _type, _source), do: :ok
end
