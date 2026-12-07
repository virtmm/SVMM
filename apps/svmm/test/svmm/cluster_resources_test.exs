defmodule Svmm.ClusterResourcesTest do
  use ExUnit.Case, async: true

  alias Svmm.ClusterResources

  defp host(uuid, opts) do
    resources =
      if opts[:report] == false,
        do: nil,
        else: %{
          networks: Keyword.get(opts, :networks, []),
          pools: Keyword.get(opts, :pools, []),
          interfaces: []
        }

    %{
      uuid: uuid,
      hostname: uuid,
      alive?: true,
      connections: [
        %{agent_id: "a-" <> uuid, connection_type: :system, alive?: true, resources: resources}
      ]
    }
  end

  test "one row per name with what each host has, nil where it has none" do
    hosts = [
      host("b", networks: [%{name: "lan"}], pools: [%{name: "nas", type: "netfs"}]),
      host("a",
        networks: [%{name: "lan"}, %{name: "dmz"}],
        pools: [%{name: "nas", type: "netfs"}, %{name: "local", type: "dir"}]
      ),
      host("c", report: false)
    ]

    r = ClusterResources.build(hosts)

    assert Enum.map(r.hosts, &{&1.uuid, &1.reported?}) == [{"a", true}, {"b", true}, {"c", false}]
    assert Enum.map(r.networks, & &1.name) == ["dmz", "lan"]

    dmz = Enum.find(r.networks, &(&1.name == "dmz"))
    assert %{name: "dmz"} = dmz.hosts["a"]
    assert dmz.hosts["b"] == nil
    refute Map.has_key?(dmz.hosts, "c")

    nas = Enum.find(r.pools, &(&1.name == "nas"))
    local = Enum.find(r.pools, &(&1.name == "local"))
    assert nas.shared
    refute local.shared
  end

  test "an empty cluster has nothing" do
    assert ClusterResources.build([]) == %{hosts: [], networks: [], pools: []}
  end
end
