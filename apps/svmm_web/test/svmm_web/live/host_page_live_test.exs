defmodule SvmmWeb.HostPageLiveTest do
  use SvmmWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Svmm.Agents.{Event, Ingress}

  defmodule StubTransport do
    @moduledoc false
    @behaviour Svmm.Agents.Transport

    @impl true
    def send_command(agent_id, command) do
      send(Application.fetch_env!(:svmm, :stub_pid), {:sent, agent_id, command})
      :ok
    end

    @impl true
    def connected?(_agent_id), do: true

    @impl true
    def connected_count, do: 1
  end

  setup [:register_and_log_in]

  setup do
    clean_inventory_on_exit()
    previous = Application.fetch_env(:svmm, :agent_transport)
    Application.put_env(:svmm, :agent_transport, StubTransport)
    Application.put_env(:svmm, :stub_pid, self())

    on_exit(fn ->
      Application.delete_env(:svmm, :stub_pid)

      case previous do
        {:ok, value} -> Application.put_env(:svmm, :agent_transport, value)
        :error -> Application.delete_env(:svmm, :agent_transport)
      end
    end)

    n = System.unique_integer([:positive])
    {:ok, agent: "pg-agent-#{n}", host: "pg-host-#{n}", uuid: "pg-vm-#{n}"}
  end

  @xml """
  <domain type='kvm'><name>vm-one</name>
    <devices>
      <disk type='file' device='disk'><source file='/var/lib/libvirt/images/vm-one.qcow2'/><target dev='vda' bus='virtio'/></disk>
      <interface type='network'><source network='default'/><model type='virtio'/></interface>
    </devices>
  </domain>
  """

  defp setup_host(ctx, state) do
    send_event(ctx.agent, :registration, %{
      connection_type: :system,
      user: "",
      agent_version: "0.2.0",
      host: %{uuid: ctx.host, hostname: "kvm", os: %{}, cpu_model: "x", cpu_count: 8}
    })

    send_event(ctx.agent, :vm, %{
      change: :added,
      uuid: ctx.uuid,
      name: "vm-one",
      state: state,
      vcpus: 2,
      memory_bytes: 2_147_483_648,
      xml: @xml
    })

    send_event(ctx.agent, :host_resources, %{
      networks: [
        %{
          name: "default",
          uuid: "n1",
          active: true,
          persistent: true,
          autostart: true,
          bridge: "virbr0",
          forward_mode: "nat",
          address: "192.168.122.1/24",
          dhcp: true
        }
      ],
      pools: [
        %{
          name: "images",
          uuid: "p1",
          active: true,
          persistent: true,
          autostart: true,
          type: "dir",
          path: "/var/lib/libvirt/images",
          capacity_bytes: 40_000_000_000,
          allocation_bytes: 2_390_000_000,
          volume_count: 1
        }
      ]
    })
  end

  defp send_event(agent, kind, payload) do
    Ingress.handle(%Event{
      kind: kind,
      agent_id: agent,
      received_at: DateTime.utc_now(),
      payload: payload
    })
  end

  test "networks and storage are collapsed cards with a count", %{conn: conn} = ctx do
    setup_host(ctx, :running)
    {:ok, view, _} = live(conn, ~p"/hosts/#{ctx.host}")

    assert has_element?(view, "#networks-card #networks-count", "1")
    assert has_element?(view, "#pools-card #pools-count", "1")
    refute has_element?(view, "#networks-card[open]")
    assert has_element?(view, "#networks-#{ctx.agent}-default-detail")
  end

  test "the host page lists the host's own interfaces and PCI devices", %{conn: conn} = ctx do
    setup_host(ctx, :running)

    send_event(ctx.agent, :host_resources, %{
      networks: [],
      pools: [],
      devices: [
        %{
          name: "pci_0000_01_00_0",
          type: "pci",
          address: "0000:01:00.0",
          vendor_id: "10de",
          product_id: "2684",
          vendor: "NVIDIA Corporation",
          product: "AD102 [GeForce RTX 4090]",
          class: "0x030000",
          iommu_group: 14,
          driver: "vfio-pci",
          numa_node: 1
        },
        %{
          name: "pci_0000_00_1f_3",
          type: "pci",
          address: "0000:00:1f.3",
          vendor_id: "8086",
          product_id: "1",
          vendor: "",
          product: "",
          class: "0x040300",
          iommu_group: -1,
          numa_node: -1,
          driver: ""
        }
      ],
      interfaces: [
        %{
          name: "br0",
          kind: "bridge",
          mac: "aa:bb",
          mtu: 1500,
          link_up: true,
          speed_mbps: 0,
          addresses: ["10.0.0.2/24"],
          master: "",
          driver: ""
        },
        %{
          name: "eno1",
          kind: "physical",
          mac: "aa:cc",
          mtu: 1500,
          link_up: true,
          speed_mbps: 10_000,
          addresses: [],
          master: "br0",
          driver: "ixgbe"
        }
      ]
    })

    {:ok, view, _} = live(conn, ~p"/hosts/#{ctx.host}")
    assert has_element?(view, "#devices-card #devices-count", "2")
    assert has_element?(view, "#host-devices", "AD102 [GeForce RTX 4090]")
    assert has_element?(view, "#host-devices", "vfio-pci")
    assert has_element?(view, "#host-devices", "14")
    assert has_element?(view, "#host-interfaces-card #host-interfaces-count", "2")
    assert has_element?(view, "#host-interfaces-br0", "10.0.0.2/24")
    assert has_element?(view, "#host-interfaces-eno1", "10 Gbit/s")
    assert has_element?(view, "#host-interfaces-eno1", "ixgbe")
  end

  test "details name the VMs that use a network and a pool", %{conn: conn} = ctx do
    setup_host(ctx, :running)
    {:ok, view, _} = live(conn, ~p"/hosts/#{ctx.host}")

    assert has_element?(view, "#networks-#{ctx.agent}-default-detail a", "vm-one")
    assert has_element?(view, "#pools-#{ctx.agent}-images-detail a", "vm-one")
    assert has_element?(view, "#networks-#{ctx.agent}-default-toggle")
  end

  test "a running VM offers shut down, a stopped one start", %{conn: conn} = ctx do
    setup_host(ctx, :running)
    {:ok, view, _} = live(conn, ~p"/hosts/#{ctx.host}")
    row = "#vm-#{ctx.agent}-#{ctx.uuid}"

    assert has_element?(view, "#{row}-stop")
    refute has_element?(view, "#{row}-start")
    assert has_element?(view, "#{row}-console")

    agent = ctx.agent
    vm = ctx.uuid
    view |> element("#{row}-stop") |> render_click()
    assert_receive {:sent, ^agent, %{action: :stop_vm, params: %{vm_uuid: ^vm, force: false}}}
  end

  test "a stopped VM can be started and has no console", %{conn: conn} = ctx do
    setup_host(ctx, :shutoff)
    {:ok, view, _} = live(conn, ~p"/hosts/#{ctx.host}")
    row = "#vm-#{ctx.agent}-#{ctx.uuid}"

    assert has_element?(view, "#{row}-start")
    refute has_element?(view, "#{row}-console")

    agent = ctx.agent
    view |> element("#{row}-start") |> render_click()
    assert_receive {:sent, ^agent, %{action: :start_vm}}
  end

  describe "volumes" do
    alias Svmm.Agents.PoolVolumes

    defp report_volumes(agent) do
      PoolVolumes.put(agent, %{
        pool: "images",
        truncated: false,
        volumes: [
          %{
            name: "vm-one.qcow2",
            path: "/var/lib/libvirt/images/vm-one.qcow2",
            format: "qcow2",
            capacity_bytes: 40_000_000_000,
            allocation_bytes: 2_390_000_000
          },
          %{
            name: "orphan.qcow2",
            path: "/var/lib/libvirt/images/orphan.qcow2",
            format: "qcow2",
            capacity_bytes: 1_000,
            allocation_bytes: 10
          }
        ]
      })
    end

    test "nothing is listed until the agent is asked", %{conn: conn} = ctx do
      setup_host(ctx, :running)
      {:ok, view, _} = live(conn, ~p"/hosts/#{ctx.host}")
      pool = "#pools-#{ctx.agent}-images"

      assert has_element?(view, "#{pool}-volumes-load", "Show volumes")
      refute has_element?(view, "#{pool}-volumes-table")

      view |> element("#{pool}-volumes-load") |> render_click()
      agent = ctx.agent
      assert_receive {:sent, ^agent, %{action: :list_volumes, params: %{pool: "images"}}}
    end

    test "the report shows size, who uses a volume and a refresh", %{conn: conn} = ctx do
      setup_host(ctx, :running)
      report_volumes(ctx.agent)
      {:ok, view, _} = live(conn, ~p"/hosts/#{ctx.host}")
      pool = "#pools-#{ctx.agent}-images"

      assert has_element?(view, "#{pool}-volumes-load", "Refresh")
      assert has_element?(view, "#{pool}-volumes-age")
      assert has_element?(view, "#{pool}-vol-vm-one_qcow2", "vm-one")
      assert has_element?(view, "#{pool}-vol-vm-one_qcow2", "2.")
      assert has_element?(view, "#{pool}-vol-vm-one_qcow2-delete[disabled]")
      refute has_element?(view, "#{pool}-vol-orphan_qcow2-delete[disabled]")
    end

    test "deleting an unused volume sends the command", %{conn: conn} = ctx do
      setup_host(ctx, :running)
      report_volumes(ctx.agent)
      {:ok, view, _} = live(conn, ~p"/hosts/#{ctx.host}")

      view |> element("#pools-#{ctx.agent}-images-vol-orphan_qcow2-delete") |> render_click()
      agent = ctx.agent

      assert_receive {:sent, ^agent,
                      %{action: :delete_volume, params: %{pool: "images", name: "orphan.qcow2"}}}
    end

    test "create, resize and clone send the command", %{conn: conn} = ctx do
      setup_host(ctx, :running)
      report_volumes(ctx.agent)
      {:ok, view, _} = live(conn, ~p"/hosts/#{ctx.host}")
      pool = "#pools-#{ctx.agent}-images"
      agent = ctx.agent

      view
      |> form("#{pool}-volume-new-form", %{
        "volume" => %{"name" => "data.qcow2", "size_gb" => "2", "format" => "qcow2"}
      })
      |> render_submit()

      assert_receive {:sent, ^agent,
                      %{
                        action: :change_volume,
                        params: %{
                          op: :create,
                          pool: "images",
                          name: "data.qcow2",
                          capacity_bytes: 2_147_483_648,
                          format: "qcow2"
                        }
                      }}

      view
      |> form("#{pool}-vol-orphan_qcow2-resize-form", %{"volume" => %{"size_gb" => "3"}})
      |> render_submit()

      assert_receive {:sent, ^agent,
                      %{
                        params: %{
                          op: :resize,
                          name: "orphan.qcow2",
                          capacity_bytes: 3_221_225_472
                        }
                      }}

      view
      |> form("#{pool}-vol-orphan_qcow2-clone-form", %{
        "volume" => %{"new_name" => "copy.raw", "format" => "raw"}
      })
      |> render_submit()

      assert_receive {:sent, ^agent,
                      %{params: %{op: :clone, new_name: "copy.raw", format: "raw"}}}

      view
      |> form("#{pool}-vol-orphan_qcow2-resize-form", %{"volume" => %{"size_gb" => ""}})
      |> render_submit()

      refute_receive {:sent, _, _}, 50
      assert has_element?(view, "#flash-error")
    end

    test "a pool the page does not show is refused", %{conn: conn} = ctx do
      setup_host(ctx, :running)
      {:ok, view, _} = live(conn, ~p"/hosts/#{ctx.host}")

      render_click(view, "volumes", %{"agent" => ctx.agent, "pool" => "nope"})
      assert render(view) =~ "not available"
      refute_received {:sent, _, _}
    end
  end

  test "the hosts list expands to the connections of a host", %{conn: conn} = ctx do
    setup_host(ctx, :running)
    {:ok, view, _} = live(conn, ~p"/hosts")

    assert has_element?(view, "#host-#{ctx.host}-connections")
    assert has_element?(view, "#host-#{ctx.host}-conn-#{ctx.agent}", ctx.agent)
  end
end
