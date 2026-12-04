defmodule SvmmWeb.VmLive.Show do
  @moduledoc """
  One VM: summary, power controls with the outcome of the commands sent, and the
  raw libvirt XML.

  The buttons offered follow the VM's power state. A press sends a command to the
  scheduler (`SvmmScheduler.submit/2`), which picks the agent, and the page follows it on
  `Svmm.Agents.Commands.topic/0`: pending, then done, failed or no answer.
  """
  use SvmmWeb, :live_view

  alias Svmm.Agents.Commands
  alias Svmm.Inventory
  alias SvmmWeb.{Format, XmlHighlight}

  # Button name => {command action, params, label}, in the order they are shown.
  @actions [
    {"start", :start_vm, %{}, "Start"},
    {"resume", :resume_vm, %{}, "Resume"},
    {"pause", :pause_vm, %{}, "Pause"},
    {"reboot", :reboot_vm, %{}, "Reboot"},
    {"stop", :stop_vm, %{force: false}, "Shut down"},
    {"force_stop", :stop_vm, %{force: true}, "Force off"}
  ]

  # Which buttons a power state allows.
  @allowed %{
    running: ~w(pause reboot stop force_stop),
    blocked: ~w(pause reboot stop force_stop),
    paused: ~w(resume force_stop),
    shutdown: ~w(force_stop),
    crashed: ~w(force_stop),
    shutoff: ~w(start)
  }

  # How many past commands the page lists.
  @history 5

  @impl true
  def mount(%{"agent_id" => agent_id, "uuid" => uuid}, _session, socket) do
    case Inventory.get_vm(agent_id, uuid) do
      nil ->
        {:ok, socket |> put_flash(:error, "VM not found") |> push_navigate(to: ~p"/vms")}

      _vm ->
        if connected?(socket), do: Phoenix.PubSub.subscribe(Svmm.PubSub, Commands.topic())

        {:ok,
         socket
         |> assign(agent_id: agent_id, uuid: uuid, page_title: "VM")
         |> assign(console_session: nil, console_command: nil, console_kind: :vnc)
         |> stream(:commands, [])
         |> load()
         |> load_commands()}
    end
  end

  @impl true
  def handle_info(:reload, socket), do: {:noreply, load(socket)}

  def handle_info({:command_updated, %{agent_id: agent_id, params: params} = record}, socket) do
    if agent_id == socket.assigns.agent_id and Map.get(params, :vm_uuid) == socket.assigns.uuid do
      {:noreply, socket |> load_commands() |> console_result(record)}
    else
      {:noreply, socket}
    end
  end

  # The agent refused to open the console (VM off, no VNC, ...): close the panel and say why.
  defp console_result(socket, %{id: id, action: :open_console, status: status} = record)
       when status in [:error, :timeout] do
    if id == socket.assigns.console_command do
      socket
      |> assign(console_session: nil, console_command: nil)
      |> put_flash(:error, "Console: " <> (failure_text(record) || "the agent did not answer."))
    else
      socket
    end
  end

  defp console_result(socket, _record), do: socket

  @impl true
  def handle_event("open_console", params, socket) do
    %{agent_id: agent_id, uuid: uuid, vm: vm} = socket.assigns
    kind = if params["kind"] == "serial", do: :serial, else: :vnc

    with true <- console_available?(vm, kind),
         nil <- socket.assigns.console_session,
         {:ok, %{session_id: sid, command_id: cid}} <-
           SvmmScheduler.open_console(uuid,
             owner: socket.assigns.current_user.username,
             kind: kind,
             agent_id: agent_id
           ) do
      {:noreply, assign(socket, console_session: sid, console_command: cid, console_kind: kind)}
    else
      {:error, reason} -> {:noreply, put_flash(socket, :error, console_error(reason))}
      _ -> {:noreply, put_flash(socket, :error, "The console is not available right now.")}
    end
  end

  def handle_event("close_console", _params, socket) do
    if sid = socket.assigns.console_session, do: Svmm.Console.close(sid)
    {:noreply, assign(socket, console_session: nil, console_command: nil)}
  end

  # The hook reports that the noVNC connection ended (by either side).
  def handle_event("console_ended", _params, socket),
    do: {:noreply, assign(socket, console_session: nil, console_command: nil)}

  def handle_event("vm_action", %{"action" => name}, socket) do
    %{agent_id: agent_id, uuid: uuid, vm: vm} = socket.assigns

    with {_name, action, params, label} <- List.keyfind(@actions, name, 0),
         true <- vm.alive? and name in allowed(vm.effective_state),
         false <- socket.assigns.pending? do
      case SvmmScheduler.submit(action, Map.merge(params, %{vm_uuid: uuid, agent_id: agent_id})) do
        {:ok, _id} -> {:noreply, socket}
        {:error, reason} -> {:noreply, put_flash(socket, :error, send_error(label, reason))}
      end
    else
      _ -> {:noreply, put_flash(socket, :error, "That action is not available right now.")}
    end
  end

  # VNC needs a system connection (see SvmmScheduler.Placement); serial works on any.
  @doc false
  def console_available?(vm, :vnc),
    do: console_available?(vm, :serial) and vm.connection_type == :system

  def console_available?(vm, :serial),
    do: vm.alive? and vm.effective_state in [:running, :blocked]

  defp console_error(:console_unsupported),
    do: "Consoles need a system libvirt connection; this VM is on a user session."

  defp console_error(:too_many_sessions), do: "Too many consoles are open. Close one first."
  defp console_error(reason), do: send_error("The console", reason)

  defp allowed(state), do: Map.get(@allowed, state, [])

  defp send_error(label, :host_offline), do: "#{label} was not sent: the host is offline."
  defp send_error(label, :vm_not_found), do: "#{label} was not sent: the VM no longer exists."

  defp send_error(label, reason) when reason in [:not_connected, :no_transport],
    do: "#{label} was not sent: the agent is not connected."

  defp send_error(label, reason), do: "#{label} was not sent (#{inspect(reason)})."

  # The commands sent to this VM, newest first.
  defp load_commands(socket) do
    %{agent_id: agent_id, uuid: uuid} = socket.assigns

    commands =
      agent_id
      |> Commands.list()
      |> Enum.filter(&(Map.get(&1.params, :vm_uuid) == uuid))
      |> Enum.take(@history)

    socket
    |> assign(:pending?, Enum.any?(commands, &(&1.status == :pending)))
    |> stream(:commands, commands, reset: true)
  end

  defp action_label(%{action: :open_console}), do: "Open console"
  defp action_label(%{action: :stop_vm, params: %{force: true}}), do: "Force off"
  defp action_label(%{action: :stop_vm}), do: "Shut down"

  defp action_label(%{action: action}) do
    case List.keyfind(@actions, action, 1) do
      {_name, _action, _params, label} -> label
      nil -> action |> Atom.to_string() |> String.replace("_", " ")
    end
  end

  # Memory: the guest tells how much it uses only once its balloon driver reports;
  # until then the bar says "waiting".
  defp memory_percent(%{memory_used_bytes: used, memory_total_bytes: total})
       when is_integer(used) and is_integer(total) and total > 0,
       do: 100 * used / total

  defp memory_percent(_usage), do: nil

  defp memory_detail(%{memory_used_bytes: used, memory_total_bytes: total} = usage)
       when is_integer(used) and is_integer(total) and total > 0,
       do:
         "#{Format.bytes(used)} of #{Format.bytes(total)} (#{Format.percent(memory_percent(usage))})"

  defp memory_detail(_usage), do: nil

  defp cpu_detail(%{cpu_percent: pct}, vcpus) when is_float(pct),
    do: "#{Format.percent(pct)} of #{vcpus} vCPU#{if vcpus == 1, do: "", else: "s"}"

  defp cpu_detail(_usage, _vcpus), do: nil

  defp status_label(:pending), do: "pending"
  defp status_label(:ok), do: "done"
  defp status_label(:error), do: "failed"
  defp status_label(:timeout), do: "no answer"

  defp status_class(:pending), do: "bg-info/15 text-info animate-pulse"
  defp status_class(:ok), do: "bg-success/15 text-success"
  defp status_class(_failed), do: "bg-error/15 text-error"

  defp failure_text(%{status: :error, result: result}) do
    code = result |> Map.get(:error_code) |> to_string() |> String.replace("_", " ")

    case Map.get(result, :message) do
      msg when msg in [nil, ""] -> code
      msg -> if code == "", do: msg, else: "#{code}: #{msg}"
    end
  end

  defp failure_text(%{status: :timeout}), do: "The agent did not answer in time."
  defp failure_text(_record), do: nil

  defp devices(xml) do
    case Svmm.VmDevices.parse(xml) do
      {:ok, devices} -> devices
      {:error, _} -> :error
    end
  end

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
        |> assign(:devices, devices(vm.xml))
        |> assign(:page_title, vm.name)
    end
  end

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :actions, @actions)

    ~H"""
    <Layouts.app flash={@flash} current_user={@current_user} active={:vms}>
      <.link navigate={~p"/vms"} class="text-sm text-base-content/60 hover:underline">&larr; VMs</.link>

      <.page_header title={@vm.name} subtitle={@vm.uuid}>
        <:actions>
          <div id="vm-actions" class="flex flex-wrap items-center gap-2">
            <%= for {name, _action, _params, label} <- @actions, name in allowed(@vm.effective_state), @vm.alive? do %>
              <button
                type="button"
                id={"vm-action-#{name}"}
                phx-click="vm_action"
                phx-value-action={name}
                disabled={@pending? or @removed?}
                data-confirm={
                  if name in ~w(force_stop reboot),
                    do: "#{label} #{@vm.name}? Unsaved work in the guest can be lost."
                }
                class={[
                  "rounded-md border px-3 py-1 text-sm transition-colors disabled:cursor-not-allowed disabled:opacity-50",
                  if(name == "force_stop",
                    do: "border-error/40 text-error hover:bg-error/10",
                    else: "border-base-300 hover:bg-base-200"
                  )
                ]}
              >
                {label}
              </button>
            <% end %>
            <button
              :if={console_available?(@vm, :vnc)}
              type="button"
              id="vm-action-console"
              phx-click="open_console"
              phx-value-kind="vnc"
              disabled={@console_session != nil or @removed?}
              class="rounded-md border border-primary/40 px-3 py-1 text-sm text-primary transition-colors hover:bg-primary/10 disabled:cursor-not-allowed disabled:opacity-50"
            >
              Console
            </button>
            <a
              :if={console_available?(@vm, :vnc)}
              id="vm-action-console-window"
              href={~p"/vms/#{@agent_id}/#{@uuid}/console"}
              target="_blank"
              rel="noopener"
              phx-click="close_console"
              class="rounded-md border border-primary/40 px-3 py-1 text-sm text-primary transition-colors hover:bg-primary/10"
            >
              Console in a new window
            </a>
            <button
              :if={console_available?(@vm, :serial)}
              type="button"
              id="vm-action-serial"
              phx-click="open_console"
              phx-value-kind="serial"
              disabled={@console_session != nil or @removed?}
              class="rounded-md border border-primary/40 px-3 py-1 text-sm text-primary transition-colors hover:bg-primary/10 disabled:cursor-not-allowed disabled:opacity-50"
            >
              Serial
            </button>
          </div>
          <.state_badge state={@vm.effective_state} />
        </:actions>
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

      <section
        :if={@vm.alive? and @vm.effective_state in [:running, :blocked]}
        id="vm-usage"
        class="mt-4 grid gap-4 sm:grid-cols-2"
        aria-label="Usage"
      >
        <.usage_bar
          id="usage-memory"
          label="Memory"
          percent={memory_percent(@vm.usage)}
          detail={memory_detail(@vm.usage)}
        />
        <.usage_bar
          id="usage-cpu"
          label="CPU"
          percent={@vm.usage && @vm.usage.cpu_percent}
          detail={cpu_detail(@vm.usage, @vm.vcpus)}
        />
      </section>

      <p :if={!@vm.alive?} class="mt-3 text-sm text-base-content/60">
        The host is offline. Power state is unknown; the XML below is the last one reported.
      </p>

      <section :if={@console_session} id="vm-console-panel" class="mt-6">
        <div class="mb-2 flex items-center justify-between">
          <h2
            id="console-title"
            class="text-sm font-semibold uppercase tracking-wide text-base-content/60"
          >
            {if @console_kind == :serial, do: "Serial console", else: "Console"}
          </h2>
          <div class="flex items-center gap-2">
            <%!-- The window opens its own console, so this one is closed. --%>
            <a
              :if={@console_kind == :vnc}
              id="pop-out-console"
              href={~p"/vms/#{@agent_id}/#{@uuid}/console"}
              target="_blank"
              rel="noopener"
              phx-click="close_console"
              class="rounded-md border border-base-300 px-2 py-1 text-sm hover:bg-base-200"
            >
              Open in a new window
            </a>
            <button
              type="button"
              id="close-console"
              phx-click="close_console"
              class="rounded-md border border-base-300 px-2 py-1 text-sm hover:bg-base-200"
            >
              Close
            </button>
          </div>
        </div>
        <div
          id={"vm-console-#{@console_session}"}
          phx-hook={if @console_kind == :serial, do: ".Serial", else: ".Console"}
          phx-update="ignore"
          data-session={@console_session}
          class="overflow-hidden rounded-xl border border-base-300 bg-black"
        >
          <div data-screen class="h-[32rem] w-full"></div>
        </div>
        <script :type={Phoenix.LiveView.ColocatedHook} name=".Console">
          import RFB from "@/vendor/novnc/lib/rfb.js"

          export default {
            mounted() {
              const proto = window.location.protocol === "https:" ? "wss" : "ws"
              const session = encodeURIComponent(this.el.dataset.session)
              // Same CSRF token as LiveView: the socket only sees the login session with it.
              const csrf = encodeURIComponent(
                document.querySelector("meta[name='csrf-token']").getAttribute("content")
              )
              const url = `${proto}://${window.location.host}/console/websocket?session=${session}&_csrf_token=${csrf}`

              this.rfb = new RFB(this.el.querySelector("[data-screen]"), url, {wsProtocols: ["binary"]})
              this.rfb.scaleViewport = true
              this.rfb.resizeSession = false

              // A VNC password set in libvirt is asked for here and never stored.
              this.rfb.addEventListener("credentialsrequired", () => {
                const password = window.prompt("VNC password")
                if (password === null) {
                  this.rfb.disconnect()
                } else {
                  this.rfb.sendCredentials({password})
                }
              })
              this.rfb.addEventListener("disconnect", () => {
                this.rfb = null
                this.pushEvent("console_ended", {})
              })
            },
            destroyed() {
              if (this.rfb) {
                const rfb = this.rfb
                this.rfb = null
                rfb.disconnect()
              }
            }
          }
        </script>
        <script :type={Phoenix.LiveView.ColocatedHook} name=".Serial">
          import {Terminal} from "@/vendor/xterm/xterm.mjs"
          import {FitAddon} from "@/vendor/xterm/addon-fit.mjs"

          export default {
            mounted() {
              const proto = window.location.protocol === "https:" ? "wss" : "ws"
              const session = encodeURIComponent(this.el.dataset.session)
              // Same CSRF token as LiveView: the socket only sees the login session with it.
              const csrf = encodeURIComponent(
                document.querySelector("meta[name='csrf-token']").getAttribute("content")
              )
              const url = `${proto}://${window.location.host}/console/websocket?session=${session}&_csrf_token=${csrf}`

              this.term = new Terminal({cursorBlink: true, convertEol: false, fontSize: 14})
              this.fit = new FitAddon()
              this.term.loadAddon(this.fit)
              this.term.open(this.el.querySelector("[data-screen]"))
              this.fit.fit()
              this.onResize = () => this.fit.fit()
              window.addEventListener("resize", this.onResize)

              const encoder = new TextEncoder()
              this.ws = new WebSocket(url, ["binary"])
              this.ws.binaryType = "arraybuffer"
              this.ws.onmessage = event => this.term.write(new Uint8Array(event.data))
              this.ws.onclose = () => this.pushEvent("console_ended", {})
              this.term.onData(data => {
                if (this.ws && this.ws.readyState === WebSocket.OPEN) this.ws.send(encoder.encode(data))
              })
              this.term.focus()
            },
            destroyed() {
              window.removeEventListener("resize", this.onResize)
              if (this.ws) {
                this.ws.onclose = null
                this.ws.close()
              }
              if (this.term) this.term.dispose()
            }
          }
        </script>
      </section>

      <section class="mt-8" aria-labelledby="devices-title">
        <h2
          id="devices-title"
          class="mb-2 text-sm font-semibold uppercase tracking-wide text-base-content/60"
        >
          Disks
        </h2>
        <p :if={@devices == :error} id="devices-error" class="text-sm text-base-content/60">
          The VM's XML could not be read, so its devices are not listed.
        </p>
        <.disks_table :if={@devices != :error} id="vm-disks" disks={@devices.disks} />

        <h2
          :if={@devices != :error}
          class="mb-2 mt-6 text-sm font-semibold uppercase tracking-wide text-base-content/60"
        >
          Network interfaces
        </h2>
        <.interfaces_table
          :if={@devices != :error}
          id="vm-interfaces"
          interfaces={@devices.interfaces}
        />
      </section>

      <section class="mt-8" aria-labelledby="commands-title">
        <h2
          id="commands-title"
          class="mb-2 text-sm font-semibold uppercase tracking-wide text-base-content/60"
        >
          Recent actions
        </h2>
        <ul
          id="vm-commands"
          phx-update="stream"
          class="divide-y divide-base-300 rounded-xl border border-base-300 text-sm"
        >
          <li id="vm-commands-empty" class="hidden px-4 py-3 text-base-content/60 only:block">
            No actions sent to this VM yet.
          </li>
          <li
            :for={{id, cmd} <- @streams.commands}
            id={id}
            data-status={cmd.status}
            class="flex flex-wrap items-center justify-between gap-2 px-4 py-2"
          >
            <div>
              <span class="font-medium">{action_label(cmd)}</span>
              <span :if={failure_text(cmd)} class="ml-2 text-base-content/70">
                {failure_text(cmd)}
              </span>
            </div>
            <div class="flex items-center gap-3 text-xs text-base-content/60">
              <span>{Format.ago(cmd.sent_at, @now)}</span>
              <span class={[
                "inline-flex rounded-full px-2 py-0.5 font-medium",
                status_class(cmd.status)
              ]}>
                {status_label(cmd.status)}
              </span>
            </div>
          </li>
        </ul>
      </section>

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
