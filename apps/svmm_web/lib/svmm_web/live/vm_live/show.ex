defmodule SvmmWeb.VmLive.Show do
  @moduledoc "One VM: summary and the raw libvirt XML."
  use SvmmWeb, :live_view

  alias Svmm.Inventory
  alias SvmmWeb.{Format, XmlHighlight}

  @impl true
  def mount(%{"agent_id" => agent_id, "uuid" => uuid}, _session, socket) do
    case Inventory.get_vm(agent_id, uuid) do
      nil ->
        {:ok, socket |> put_flash(:error, "VM not found") |> push_navigate(to: ~p"/vms")}

      _vm ->
        {:ok, socket |> assign(agent_id: agent_id, uuid: uuid, page_title: "VM") |> load()}
    end
  end

  @impl true
  def handle_info(:reload, socket), do: {:noreply, load(socket)}

  defp load(socket) do
    now = DateTime.utc_now()

    case Inventory.get_vm(socket.assigns.agent_id, socket.assigns.uuid, now) do
      # The VM was removed while the page was open: keep showing what we had.
      nil ->
        assign(socket, :removed?, true)

      vm ->
        socket
        |> assign(:now, now)
        |> assign(:vm, vm)
        |> assign(:removed?, false)
        |> assign(:page_title, vm.name)
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_user={@current_user} active={:vms}>
      <.link navigate={~p"/vms"} class="text-sm text-base-content/60 hover:underline">&larr; VMs</.link>

      <.page_header title={@vm.name} subtitle={@vm.uuid}>
        <:actions><.state_badge state={@vm.effective_state} /></:actions>
      </.page_header>

      <p
        :if={@removed?}
        id="vm-removed"
        class="mb-4 rounded-lg border border-warning/40 bg-warning/10 px-4 py-2 text-sm"
      >
        This VM no longer exists on its host. The last known data is shown.
      </p>

      <dl
        class="grid gap-px overflow-hidden rounded-xl border border-base-300 bg-base-300 text-sm sm:grid-cols-2 lg:grid-cols-4"
        id="vm-summary"
      >
        <div class="bg-base-100 px-4 py-3">
          <dt class="text-xs text-base-content/60">Host</dt>
          <dd>
            <.link :if={@vm.host_uuid} navigate={~p"/hosts/#{@vm.host_uuid}"} class="hover:underline">
              {@vm.host_name}
            </.link>
            <span :if={!@vm.host_uuid}>unknown</span>
          </dd>
        </div>
        <div class="bg-base-100 px-4 py-3">
          <dt class="text-xs text-base-content/60">Cluster</dt>
          <dd>{@vm.cluster_name}</dd>
        </div>
        <div class="bg-base-100 px-4 py-3">
          <dt class="text-xs text-base-content/60">Connection</dt>
          <dd><.connection_badge type={@vm.connection_type} /></dd>
        </div>
        <div class="bg-base-100 px-4 py-3">
          <dt class="text-xs text-base-content/60">vCPU / memory</dt>
          <dd>{@vm.vcpus} / {Format.bytes(@vm.memory_bytes)}</dd>
        </div>
      </dl>

      <p :if={!@vm.alive?} class="mt-3 text-sm text-base-content/60">
        The host is offline. Power state is unknown; the XML below is the last one reported.
      </p>

      <section class="mt-8" aria-labelledby="xml-title">
        <div class="mb-2 flex items-center justify-between">
          <h2
            id="xml-title"
            class="text-sm font-semibold uppercase tracking-wide text-base-content/60"
          >
            Raw XML
          </h2>
          <div class="flex items-center gap-3 text-xs text-base-content/60">
            <span id="xml-updated">updated {Format.ago(@vm.updated_at, @now)}</span>
            <button
              type="button"
              id="copy-xml"
              phx-click={JS.dispatch("phx:copy", to: "#vm-xml")}
              class="rounded-md border border-base-300 px-2 py-1 text-sm hover:bg-base-200"
            >
              Copy
            </button>
          </div>
        </div>
        <pre
          id="vm-xml"
          class="max-h-[40rem] overflow-auto rounded-xl border border-base-300 bg-base-200/40 p-4 font-mono text-xs leading-relaxed"
        ><code>{XmlHighlight.to_safe_html(@vm.xml)}</code></pre>
        <p :if={@vm.xml in [nil, ""]} class="mt-2 text-sm text-base-content/60">
          The agent did not report any XML for this VM.
        </p>
      </section>
    </Layouts.app>
    """
  end
end
