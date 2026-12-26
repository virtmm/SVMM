defmodule SvmmWeb.ClusterScopeTest do
  use SvmmWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Svmm.Agents.{Event, Ingress}
  alias Svmm.Inventory
  alias SvmmWeb.Scope

  setup [:register_and_log_in]

  setup do
    clean_inventory_on_exit()
    n = System.unique_integer([:positive])
    {:ok, a} = Inventory.create_cluster("scope-a-#{n}")
    {:ok, b} = Inventory.create_cluster("scope-b-#{n}")
    one = vm_in(a, "scope-one-#{n}", n)
    two = vm_in(b, "scope-two-#{n}", n)
    {:ok, a: a, b: b, one: one, two: two, n: n}
  end

  defp vm_in(cluster, name, n) do
    agent = "agent-#{name}"
    host = "host-#{name}"

    send_event(agent, :registration, %{
      connection_type: :system,
      user: "",
      agent_version: "0.2.0",
      host: %{uuid: host, hostname: host, os: %{}, cpu_model: "x", cpu_count: 1}
    })

    :ok = Inventory.assign_host(host, cluster.id)

    send_event(agent, :vm, %{
      change: :added,
      uuid: "uuid-#{name}-#{n}",
      name: name,
      state: :running,
      vcpus: 1,
      memory_bytes: 1024,
      xml: "<domain type='kvm'><name>#{name}</name></domain>"
    })

    %{agent: agent, host: host, name: name, uuid: "uuid-#{name}-#{n}"}
  end

  defp send_event(agent, kind, payload) do
    Ingress.handle(%Event{
      kind: kind,
      agent_id: agent,
      received_at: DateTime.utc_now(),
      payload: payload
    })
  end

  defp pick(conn, cluster, return_to \\ "/vms"),
    do: put(conn, ~p"/scope/cluster?#{[cluster: cluster.id, return_to: return_to]}")

  describe "SvmmWeb.Scope" do
    test "a picked cluster narrows what an admin sees", %{a: a, one: one, two: two} do
      admin = %{username: "root", roles: ["admin"], clusters: []}
      all = Scope.new(admin)
      picked = Scope.new(admin, a.id)

      names = fn scope -> Inventory.list_vms() |> Scope.vms(scope) |> Enum.map(& &1.name) end
      assert one.name in names.(all) and two.name in names.(all)
      assert one.name in names.(picked)
      refute two.name in names.(picked)
      assert Scope.view_principal(picked).clusters == [a.id]
      assert Scope.view_principal(all).clusters == :all
    end

    test "a cluster the user may not see, or that does not exist, is no pick", %{a: a, b: b} do
      user = %{username: "ann", roles: ["viewer"], clusters: [a.id]}
      assert Scope.new(user, b.id).cluster_id == nil
      assert Scope.new(user, "no-such-cluster").cluster_id == nil
      assert Scope.new(user, a.id).cluster_id == a.id
    end
  end

  describe "the header" do
    test "no pick: a quiet bar with every cluster to pick", %{conn: conn, a: a, b: b} do
      {:ok, view, _} = live(conn, ~p"/vms")
      assert has_element?(view, "#scope-bar[data-scope=all]")
      assert has_element?(view, "#scope-pick-#{a.id}")
      assert has_element?(view, "#scope-pick-#{b.id}")
      refute has_element?(view, "#scope-active")
    end

    test "the pick is kept, shown and narrows the lists and the tree",
         %{conn: conn, a: a, b: b, one: one, two: two} do
      conn = pick(conn, a)
      assert redirected_to(conn) == "/vms"

      {:ok, view, html} = live(recycle(conn), ~p"/vms")
      assert has_element?(view, "#scope-bar[data-scope=cluster]")
      assert has_element?(view, "#scope-active", a.name)
      assert has_element?(view, "#scope-clear")
      assert html =~ one.name
      refute html =~ two.name
      assert has_element?(view, "#tree-cluster-#{a.id}")
      refute has_element?(view, "#tree-cluster-#{b.id}")

      {:ok, _hosts, hosts_html} = live(recycle(conn), ~p"/hosts")
      assert hosts_html =~ one.host
      refute hosts_html =~ two.host
    end

    test "back to all clusters", %{conn: conn, a: a, two: two} do
      conn = conn |> pick(a) |> recycle() |> delete(~p"/scope/cluster?#{[return_to: "/hosts"]}")
      assert redirected_to(conn) == "/hosts"
      {:ok, _view, html} = live(recycle(conn), ~p"/vms")
      assert html =~ two.name
    end

    test "the page to return to must be a path of this server", %{conn: conn, a: a} do
      assert redirected_to(pick(conn, a, "//evil.example/x")) == "/"
      assert redirected_to(pick(conn, a, "https://evil.example")) == "/"
      assert redirected_to(pick(conn, a, "/\\evil.example")) == "/"
    end

    test "a user cannot pick a cluster they may not see", %{conn: conn, a: a, b: b, two: two} do
      %{conn: conn} = log_in_as(conn, ["viewer"], [a.id])
      conn = pick(conn, b)
      {:ok, _view, html} = live(recycle(conn), ~p"/vms")
      refute html =~ two.name
      refute has_element?(live_view_of(conn), "#scope-active")
    end
  end

  describe "a host or VM opened by its URL" do
    test "drops the pick of another cluster, like All clusters", %{
      conn: conn,
      a: a,
      one: one,
      two: two
    } do
      conn = conn |> pick(a) |> recycle() |> get(~p"/hosts/#{two.host}")
      assert html_response(conn, 200) =~ ~s(data-scope="all")
      refute html_response(conn, 200) =~ "scope-active"
      # The browser keeps the cleared session: the next page shows every cluster again.
      {:ok, vms, html} = live(recycle(conn), ~p"/vms")
      assert has_element?(vms, "#scope-bar[data-scope=all]")
      assert html =~ one.name and html =~ two.name
    end

    test "a VM of another cluster does the same", %{conn: conn, a: a, two: two} do
      conn = pick(conn, a)
      {:ok, view, _} = live(recycle(conn), ~p"/vms/#{two.agent}/#{two.uuid}")
      assert has_element?(view, "#scope-bar[data-scope=all]")
    end

    test "keeps the pick when the page is of the picked cluster", %{conn: conn, a: a, one: one} do
      conn = pick(conn, a)
      {:ok, view, _} = live(recycle(conn), ~p"/hosts/#{one.host}")
      assert has_element?(view, "#scope-bar[data-scope=cluster]")
      {:ok, view, _} = live(recycle(conn), ~p"/vms/#{one.agent}/#{one.uuid}")
      assert has_element?(view, "#scope-bar[data-scope=cluster]")
    end

    test "a host that does not exist leaves the pick alone", %{conn: conn, a: a} do
      conn = pick(conn, a)
      conn = get(recycle(conn), ~p"/hosts/no-such-host")
      assert conn.status in [200, 302]
      {:ok, view, _} = live(recycle(conn), ~p"/vms")
      assert has_element?(view, "#scope-bar[data-scope=cluster]")
    end
  end

  describe "the VM list is a stream that follows the inventory" do
    test "a state change updates its row and a removed VM leaves", %{
      conn: conn,
      one: one,
      two: two
    } do
      {:ok, view, _} = live(conn, ~p"/vms")
      row = "#vm-#{one.agent}-#{one.uuid}"
      assert has_element?(view, row, "running")

      send_event(one.agent, :vm, %{
        change: :modified,
        uuid: one.uuid,
        name: one.name,
        state: :shutoff,
        vcpus: 1,
        memory_bytes: 1024,
        xml: "<domain type='kvm'><name>#{one.name}</name></domain>"
      })

      send(view.pid, :reload)
      assert render(view) =~ "shutoff"
      assert has_element?(view, row, "shutoff")
      assert has_element?(view, "#vm-#{two.agent}-#{two.uuid}")

      send_event(two.agent, :vm, %{change: :removed, uuid: two.uuid, name: two.name})
      send(view.pid, :reload)
      render(view)
      refute has_element?(view, "#vm-#{two.agent}-#{two.uuid}")
      assert has_element?(view, row)
    end
  end

  defp live_view_of(conn) do
    {:ok, view, _} = live(recycle(conn), ~p"/vms")
    view
  end
end
