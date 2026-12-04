defmodule SvmmWeb.VmLive.Console do
  @moduledoc """
  The VNC console of a VM on a page of its own, opened from the VM page in a new window.

  The screen fills the window and scales with it, so the operator can resize the
  window to suit. The page opens its own console session when it is connected (see
  `SvmmScheduler.open_console/2`), follows the command that asks the agent to open
  the tunnel, and closes the session when the window goes away.
  """
  use SvmmWeb, :live_view

  alias Svmm.Agents.Commands
  alias Svmm.Inventory
  alias SvmmWeb.VmLive.Show

  @impl true
  def mount(%{"agent_id" => agent_id, "uuid" => uuid}, _session, socket) do
    socket =
      assign(socket,
        page_title: "Console",
        agent_id: agent_id,
        uuid: uuid,
        name: nil,
        session: nil,
        command: nil,
        error: nil,
        ended?: false
      )

    if connected?(socket) do
      Phoenix.PubSub.subscribe(Svmm.PubSub, Commands.topic())
      {:ok, open(socket)}
    else
      {:ok, socket}
    end
  end

  defp open(%{assigns: %{agent_id: agent_id, uuid: uuid}} = socket) do
    case Inventory.get_vm(agent_id, uuid) do
      nil ->
        assign(socket, error: "The VM no longer exists.")

      vm ->
        socket = assign(socket, name: vm.name)

        with true <- Show.console_available?(vm, :vnc),
             {:ok, %{session_id: sid, command_id: cid}} <-
               SvmmScheduler.open_console(uuid,
                 owner: socket.assigns.current_user.username,
                 kind: :vnc,
                 agent_id: agent_id
               ) do
          assign(socket, session: sid, command: cid)
        else
          {:error, :console_unsupported} ->
            assign(socket, error: "Consoles need a system libvirt connection.")

          {:error, :too_many_sessions} ->
            assign(socket, error: "Too many consoles are open. Close one first.")

          {:error, reason} ->
            assign(socket, error: "The console could not be opened (#{inspect(reason)}).")

          _ ->
            assign(socket, error: "The VM is not running, so it has no console.")
        end
    end
  end

  @impl true
  def handle_info({:command_updated, %{id: id, status: status} = record}, socket)
      when status in [:error, :timeout] do
    if id == socket.assigns.command do
      {:noreply, assign(socket, session: nil, error: failure_text(record))}
    else
      {:noreply, socket}
    end
  end

  def handle_info(_other, socket), do: {:noreply, socket}

  @impl true
  def handle_event("console_ended", _params, socket),
    do: {:noreply, assign(socket, session: nil, ended?: true)}

  @impl true
  def terminate(_reason, %{assigns: %{session: sid}}) when is_binary(sid),
    do: Svmm.Console.close(sid)

  def terminate(_reason, _socket), do: :ok

  defp failure_text(%{status: :timeout}), do: "The agent did not answer in time."

  defp failure_text(%{result: %{message: msg}}) when is_binary(msg) and msg != "",
    do: "The agent refused: " <> msg

  defp failure_text(_record), do: "The agent could not open the console."

  @impl true
  def render(assigns) do
    ~H"""
    <div class="fixed inset-0 flex flex-col bg-black text-white">
      <div class="flex items-center justify-between bg-base-300 px-3 py-1 text-sm text-base-content">
        <span id="console-window-title">{@name || "VM"} &middot; console</span>
        <.link
          navigate={~p"/vms/#{@agent_id}/#{@uuid}"}
          class="rounded-md border border-base-content/20 px-2 py-0.5 hover:bg-base-200"
        >
          VM page
        </.link>
      </div>

      <p
        :if={@error}
        id="console-error"
        class="m-4 rounded-lg border border-error/40 bg-error/10 px-4 py-2 text-sm"
      >
        {@error}
      </p>
      <p :if={@ended? and !@error} id="console-ended" class="m-4 text-sm">
        The console was closed. Reload the page to connect again.
      </p>

      <div
        :if={@session}
        id={"vm-console-#{@session}"}
        phx-hook=".Console"
        phx-update="ignore"
        data-session={@session}
        class="min-h-0 flex-1 overflow-hidden"
      >
        <div data-screen class="h-full w-full"></div>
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
            // The picture scales to the window; the guest keeps its own resolution.
            this.rfb.scaleViewport = true
            this.rfb.resizeSession = false
            this.rfb.focus()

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
    </div>
    """
  end
end
