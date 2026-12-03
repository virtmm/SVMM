defmodule SvmmWeb.VmNewLiveTest do
  use SvmmWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Svmm.Agents.{Commands, Event, Ingress}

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
    agent = "new-agent-#{n}"
    host = "new-host-#{n}"

    Ingress.handle(%Event{
      kind: :registration,
      agent_id: agent,
      received_at: DateTime.utc_now(),
      payload: %{
        connection_type: :system,
        user: "",
        agent_version: "0.2.0",
        host: %{
          uuid: host,
          hostname: "kvm-#{n}",
          os: %{},
          cpu_model: "x",
          cpu_count: 8,
          memory_bytes: 16 * 1_073_741_824,
          capabilities: %{guest_architectures: ["x86_64"], hardware_virtualization: true}
        }
      }
    })

    {:ok, agent: agent, host: host, name: "created-#{n}"}
  end

  defp add_vm(agent, uuid, name) do
    Ingress.handle(%Event{
      kind: :vm,
      agent_id: agent,
      received_at: DateTime.utc_now(),
      payload: %{
        change: :added,
        uuid: uuid,
        name: name,
        state: :shutoff,
        vcpus: 1,
        memory_bytes: 1024,
        xml: "<domain/>"
      }
    })
  end

  defp options_form(ctx, overrides \\ %{}) do
    Map.merge(
      %{"name" => ctx.name, "memory_mib" => "1024", "vcpus" => "1", "source_path" => "/a.iso"},
      overrides
    )
  end

  test "the VMs page links to the form", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/vms")
    assert has_element?(view, "#create-vm-link")
    {:ok, _view, html} = live(conn, ~p"/vms/new")
    assert html =~ "Create VM"
  end

  test "creating from options sends create_vm to the scheduler's host", %{conn: conn} = ctx do
    {:ok, view, _} = live(conn, ~p"/vms/new")

    view |> form("#create-vm-form", vm: options_form(ctx)) |> render_submit()

    agent = ctx.agent
    assert_receive {:sent, ^agent, %{id: id, action: :create_vm, params: params}}

    assert %{start: true, spec: %{name: name, memory_bytes: 1_073_741_824, vcpus: 1} = spec} =
             params

    assert name == ctx.name
    assert spec.source == %{kind: :iso, path: "/a.iso"}
    assert has_element?(view, "#create-pending")

    # The agent answers; the page opens the VM once it is reported.
    uuid = "created-uuid-#{System.unique_integer([:positive])}"
    add_vm(agent, uuid, ctx.name)
    :ok = Commands.complete(id, agent, %{status: :ok, data: %{"vm_uuid" => uuid, "name" => name}})

    assert_redirect(view, "/vms/#{agent}/#{uuid}")
  end

  test "field errors are shown and nothing is sent", %{conn: conn} = ctx do
    {:ok, view, _} = live(conn, ~p"/vms/new")

    html =
      view
      |> form("#create-vm-form",
        vm: options_form(ctx, %{"name" => "bad name", "memory_mib" => "1"})
      )
      |> render_submit()

    assert html =~ "letters, digits"
    assert html =~ "At least 64 MiB"
    refute_received {:sent, _, _}
  end

  test "nothing to boot is refused", %{conn: conn} = ctx do
    {:ok, view, _} = live(conn, ~p"/vms/new")

    view
    |> form("#create-vm-form",
      vm: options_form(ctx, %{"disk_kind" => "none", "source_kind" => "none"})
    )
    |> render_submit()

    assert has_element?(view, "#create-base-error", "Nothing to boot")
    refute_received {:sent, _, _}
  end

  test "the XML tab sends define_vm", %{conn: conn} = ctx do
    {:ok, view, _} = live(conn, ~p"/vms/new")
    view |> element("#tab-xml") |> render_click()
    assert has_element?(view, "#xml-panel")
    refute has_element?(view, "#options-panel")

    html = view |> form("#create-vm-form", vm: %{"xml" => "  "}) |> render_submit()
    assert html =~ "Paste the domain XML"

    view
    |> form("#create-vm-form",
      vm: %{"xml" => "<domain/>", "host" => ctx.host, "start" => "false"}
    )
    |> render_submit()

    agent = ctx.agent

    assert_receive {:sent, ^agent,
                    %{action: :define_vm, params: %{xml: "<domain/>", start: false}}}
  end

  test "a failed command is shown, and links the VM when it was defined", %{conn: conn} = ctx do
    {:ok, view, _} = live(conn, ~p"/vms/new")
    view |> form("#create-vm-form", vm: options_form(ctx)) |> render_submit()
    agent = ctx.agent
    assert_receive {:sent, ^agent, %{id: id}}

    result = %{
      status: :error,
      error_code: :hypervisor_error,
      message: "could not start",
      data: %{"vm_uuid" => "half-made"}
    }

    :ok = Commands.complete(id, agent, result)

    assert render_until(view, "#create-failure")
    assert has_element?(view, "#create-failure", "hypervisor error: could not start")
    assert has_element?(view, ~s(#create-failure a[href="/vms/#{agent}/half-made"]))
    refute has_element?(view, "#create-pending")
  end

  test "scheduling errors are shown", %{conn: conn} = ctx do
    {:ok, view, _} = live(conn, ~p"/vms/new")

    # 1 TiB does not fit in a 16 GiB host.
    view
    |> form("#create-vm-form", vm: options_form(ctx, %{"memory_mib" => "1048576"}))
    |> render_submit()

    assert has_element?(view, "#create-error", "enough free memory")

    # A host that vanished since the page was loaded.
    render_hook(view, "create", %{"vm" => options_form(ctx, %{"host" => "nope"})})
    assert has_element?(view, "#create-error", "no longer exists")
    refute_received {:sent, _, _}
  end

  defp render_until(view, selector, tries \\ 20) do
    cond do
      has_element?(view, selector) -> true
      tries == 0 -> false
      true -> Process.sleep(50) && render_until(view, selector, tries - 1)
    end
  end
end
