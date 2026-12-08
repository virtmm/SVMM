defmodule Svmm.Inventory.QueryTest do
  use ExUnit.Case, async: true

  alias Svmm.Inventory.Query

  defp host(uuid, name, attrs) do
    Map.merge(
      %{uuid: uuid, hostname: name, cluster_id: nil, alive?: true},
      attrs
    )
  end

  defp vm(uuid, name, attrs) do
    Map.merge(
      %{
        uuid: uuid,
        name: name,
        host_uuid: "h1",
        host_name: "alpha",
        cluster_id: nil,
        cluster_name: "Unassigned",
        effective_state: :running,
        vcpus: 2,
        memory_bytes: 1024
      },
      attrs
    )
  end

  describe "params" do
    test "filters default to empty and ignore unknown keys and bad values" do
      assert Query.host_filters(%{}) == %{"cluster" => "", "state" => "", "q" => ""}

      assert Query.host_filters(%{"q" => "x", "evil" => "y", "cluster" => 5}) ==
               %{"cluster" => "", "state" => "", "q" => "x"}

      assert Query.vm_filters(%{"host" => "h1"}) ==
               %{"cluster" => "", "host" => "h1", "state" => "", "q" => "", "origin" => ""}
    end

    test "sort falls back to name ascending when invalid or incomplete" do
      assert Query.vm_sort(%{}) == {"name", :asc}
      assert Query.vm_sort(%{"sort" => "vcpus", "dir" => "desc"}) == {"vcpus", :desc}
      assert Query.vm_sort(%{"sort" => "evil", "dir" => "asc"}) == {"name", :asc}
      assert Query.vm_sort(%{"sort" => "vcpus", "dir" => "sideways"}) == {"name", :asc}
      assert Query.vm_sort(%{"sort" => "vcpus"}) == {"name", :asc}
    end

    test "lists the sortable columns" do
      assert "memory" in Query.vm_sorts()
    end
  end

  describe "hosts/2" do
    setup do
      %{
        views: [
          host("h2", "beta", %{cluster_id: "c1", alive?: false}),
          host("h1", "Alpha", %{cluster_id: "c1"}),
          host("h3", "", %{})
        ]
      }
    end

    test "no filters: all, sorted by display name (UUID when no hostname)", %{views: views} do
      assert views |> Query.hosts(Query.host_filters(%{})) |> Enum.map(& &1.uuid) == [
               "h1",
               "h2",
               "h3"
             ]
    end

    test "by cluster, unassigned and state", %{views: views} do
      uuids = fn params ->
        views |> Query.hosts(Query.host_filters(params)) |> Enum.map(& &1.uuid)
      end

      assert uuids.(%{"cluster" => "c1"}) == ["h1", "h2"]
      assert uuids.(%{"cluster" => "unassigned"}) == ["h3"]
      assert uuids.(%{"state" => "offline"}) == ["h2"]
      assert uuids.(%{"state" => "alive"}) == ["h1", "h3"]
      assert uuids.(%{"state" => "whatever"}) == ["h1", "h2", "h3"]
    end

    test "text search matches name or UUID, ignoring case and spaces", %{views: views} do
      uuids = fn q ->
        views |> Query.hosts(Query.host_filters(%{"q" => q})) |> Enum.map(& &1.uuid)
      end

      assert uuids.(" ALPHA ") == ["h1"]
      assert uuids.("h3") == ["h3"]
      assert uuids.("zzz") == []
    end
  end

  describe "vms/3" do
    setup do
      %{
        views: [
          vm("v1", "zeta", %{vcpus: 8, memory_bytes: 10, cluster_id: "c1", cluster_name: "Lab"}),
          vm("v2", "Alpha-vm", %{
            vcpus: 1,
            memory_bytes: 30,
            effective_state: :paused,
            host_uuid: "h2",
            host_name: "beta"
          }),
          vm("v3", "mid", %{
            vcpus: 4,
            memory_bytes: 20,
            effective_state: :unknown_host_offline,
            host_uuid: nil,
            host_name: nil,
            cluster_name: "Zed"
          })
        ]
      }
    end

    defp names(views, params) do
      views
      |> Query.vms(Query.vm_filters(params), Query.vm_sort(params))
      |> Enum.map(& &1.uuid)
    end

    test "defaults to name ascending, case-insensitive", %{views: views} do
      assert names(views, %{}) == ["v2", "v3", "v1"]
    end

    test "filters", %{views: views} do
      assert names(views, %{"host" => "h2"}) == ["v2"]
      assert names(views, %{"state" => "paused"}) == ["v2"]
      assert names(views, %{"state" => "unknown_host_offline"}) == ["v3"]
      assert names(views, %{"cluster" => "c1"}) == ["v1"]
      assert names(views, %{"cluster" => "unassigned"}) == ["v2", "v3"]
      assert names(views, %{"q" => "ZETA"}) == ["v1"]
      assert names(views, %{"q" => "v3"}) == ["v3"]
    end

    test "every sort column, both directions", %{views: views} do
      expected = %{
        "name" => ["v2", "v3", "v1"],
        "state" => ["v2", "v1", "v3"],
        "host" => ["v3", "v1", "v2"],
        "cluster" => ["v1", "v2", "v3"],
        "vcpus" => ["v2", "v3", "v1"],
        "memory" => ["v1", "v3", "v2"]
      }

      for col <- Query.vm_sorts() do
        assert names(views, %{"sort" => col, "dir" => "asc"}) == expected[col], col
        assert names(views, %{"sort" => col, "dir" => "desc"}) == Enum.reverse(expected[col]), col
      end
    end

    test "vms/2 uses the default sort", %{views: views} do
      assert views |> Query.vms(Query.vm_filters(%{})) |> Enum.map(& &1.uuid) == [
               "v2",
               "v3",
               "v1"
             ]
    end
  end

  describe "search by address" do
    test "q also finds a VM by a reported IP address or a MAC" do
      agent = "query-agent-#{System.unique_integer([:positive])}"

      :ok =
        Svmm.Agents.VmAddresses.put(agent, %{
          vms: [%{vm_uuid: "v1", interfaces: [%{addresses: [%{ip: "10.1.2.3"}]}]}]
        })

      xml =
        "<domain><devices><interface type='network'><mac address='52:54:00:AB:CD:EF'/></interface></devices></domain>"

      views = [
        vm("v1", "alpha", %{agent_id: agent, xml: "<domain/>"}),
        vm("v2", "beta", %{agent_id: agent, xml: xml})
      ]

      uuids = fn q -> views |> Query.vms(%{"q" => q}) |> Enum.map(& &1.uuid) end

      assert uuids.("10.1.2") == ["v1"]
      assert uuids.("ab:cd") == ["v2"]
      assert uuids.("alpha") == ["v1"]
      assert uuids.("192.168") == []
    end
  end
end
