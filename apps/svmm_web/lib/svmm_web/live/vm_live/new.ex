defmodule SvmmWeb.VmLive.New do
  @moduledoc """
  Create a VM, either from options (the agent builds the libvirt XML, like Cockpit's
  "Create VM" dialog) or from raw libvirt XML.

  The form goes to the scheduler (`SvmmScheduler.create_vm/2`), which picks the host
  unless one is chosen here. The page then follows the command on
  `Svmm.Agents.Commands.topic/0`: while it is pending the form is locked; on success the
  page waits for the VM to show up in the inventory and opens it; on failure it shows
  the agent's error and lets the operator correct the form.
  """
  use SvmmWeb, :live_view

  alias Svmm.Agents.{Commands, VmSpec}
  alias Svmm.Inventory

  @mib 1_048_576
  @gib 1_073_741_824
  # How long to wait for a created VM to appear in the inventory.
  @wait_ms 500
  @wait_tries 20

  @defaults %{
    "tab" => "options",
    "name" => "",
    "memory_mib" => "2048",
    "vcpus" => "2",
    "disk_kind" => "new_qcow2",
    "disk_size_gib" => "20",
    "pool" => "",
    "disk_path" => "",
    "source_kind" => "iso",
    "source_path" => "",
    "firmware" => "bios",
    "network" => "",
    "os_variant" => "",
    "vnc" => "true",
    "serial" => "true",
    "xml" => "",
    "host" => "",
    "start" => "true"
  }

  @impl true
  def mount(params, _session, socket) do
    if connected?(socket), do: Phoenix.PubSub.subscribe(Svmm.PubSub, Commands.topic())

    {:ok,
     socket
     |> assign(page_title: "Create VM", command: nil, created: nil, failure: nil, error: nil)
     |> assign(tries: 0)
     |> load_hosts()
     |> prefill_host(params["host"])}
  end

  # `/vms/new?host=UUID` (the Create VM button of a host page) comes with that host chosen.
  defp prefill_host(socket, uuid) do
    known? = Enum.any?(socket.assigns.hosts, &(&1.uuid == uuid))
    assign_form(socket, if(known?, do: %{@defaults | "host" => uuid}, else: @defaults), [])
  end

  @impl true
  def handle_info(:reload, socket), do: {:noreply, load_hosts(socket)}

  def handle_info({:command_updated, %{id: id} = record}, socket) do
    if id == socket.assigns.command do
      {:noreply, command_update(socket, record)}
    else
      {:noreply, socket}
    end
  end

  # Polls the inventory for the VM the agent says it defined.
  def handle_info(:await_vm, %{assigns: %{created: %{agent_id: agent, uuid: uuid}}} = socket) do
    cond do
      Inventory.get_vm(agent, uuid) ->
        {:noreply, push_navigate(socket, to: ~p"/vms/#{agent}/#{uuid}")}

      socket.assigns.tries >= @wait_tries ->
        {:noreply,
         socket
         |> put_flash(:info, "The VM was created; it has not been reported yet.")
         |> push_navigate(to: ~p"/vms")}

      true ->
        Process.send_after(self(), :await_vm, @wait_ms)
        {:noreply, update(socket, :tries, &(&1 + 1))}
    end
  end

  def handle_info(_other, socket), do: {:noreply, socket}

  defp command_update(socket, %{status: :ok, agent_id: agent} = record) do
    case get_in(record, [:result, :data, "vm_uuid"]) do
      uuid when is_binary(uuid) ->
        send(self(), :await_vm)
        assign(socket, created: %{agent_id: agent, uuid: uuid}, tries: 0)

      _ ->
        # An agent that does not say which VM it made: the list will show it.
        push_navigate(socket, to: ~p"/vms")
    end
  end

  defp command_update(socket, %{status: status, agent_id: agent} = record)
       when status in [:error, :timeout] do
    # A VM that was defined but would not start exists: say so and link to it.
    existing =
      case get_in(record, [:result, :data, "vm_uuid"]) do
        uuid when is_binary(uuid) -> %{agent_id: agent, uuid: uuid}
        _ -> nil
      end

    assign(socket, command: nil, failure: %{text: failure_text(record), existing: existing})
  end

  defp command_update(socket, _pending), do: socket

  @impl true
  def handle_event("validate", %{"vm" => params}, socket) do
    {:noreply, assign_form(socket, Map.merge(socket.assigns.params, params), [])}
  end

  def handle_event("tab", %{"tab" => tab}, socket) when tab in ~w(options xml) do
    {:noreply, assign_form(socket, Map.put(socket.assigns.params, "tab", tab), [])}
  end

  def handle_event("create", %{"vm" => submitted}, socket) do
    params = Map.merge(socket.assigns.params, submitted)
    socket = assign(socket, failure: nil, error: nil)

    if socket.assigns.command do
      {:noreply, socket}
    else
      refused = gate_errors(params, socket.assigns.hosts)

      case source(params) do
        {:ok, source} when refused == [] -> {:noreply, submit(socket, params, source)}
        {:ok, _source} -> {:noreply, assign_form(socket, params, refused)}
        {:error, errors} -> {:noreply, assign_form(socket, params, errors ++ refused)}
      end
    end
  end

  defp submit(socket, params, source) do
    opts = [start: params["start"] == "true"] ++ host_option(params["host"])

    case SvmmScheduler.create_vm(source, opts) do
      {:ok, %{id: id}} ->
        socket |> assign(command: id) |> assign_form(params, [])

      {:error, reason} ->
        socket |> assign(error: schedule_error(reason)) |> assign_form(params, [])
    end
  end

  defp host_option(""), do: []
  defp host_option(uuid), do: [host_uuid: uuid]

  # The raw XML tab: only checked for being present; libvirt and the agent do the rest.
  defp source(%{"tab" => "xml", "xml" => xml}) do
    if String.trim(xml) == "",
      do: {:error, [xml: "Paste the domain XML."]},
      else: {:ok, {:xml, xml}}
  end

  defp source(params) do
    attrs = %{
      name: params["name"],
      memory_bytes: scaled(params["memory_mib"], @mib),
      vcpus: params["vcpus"],
      os_variant: params["os_variant"],
      firmware: params["firmware"],
      disk_kind: params["disk_kind"],
      disk_size_bytes: scaled(params["disk_size_gib"], @gib),
      pool: params["pool"],
      disk_path: params["disk_path"],
      source_kind: params["source_kind"],
      source_path: params["source_path"],
      network: params["network"],
      vnc: params["vnc"],
      serial: params["serial"]
    }

    case VmSpec.normalize(attrs) do
      {:ok, spec} -> {:ok, {:spec, spec}}
      {:error, errors} -> {:error, form_errors(errors)}
    end
  end

  defp scaled(value, unit) do
    case Integer.parse(String.trim(value || "")) do
      {n, ""} when n > 0 -> n * unit
      _ -> 0
    end
  end

  # VmSpec talks bytes, the form talks MiB and GiB.
  defp form_errors(errors) do
    Enum.map(errors, fn
      {:memory_bytes, _} -> {:memory_mib, "At least 64 MiB."}
      {:disk_size, _} -> {:disk_size_gib, "Enter a size in GiB."}
      other -> other
    end)
  end

  defp assign_form(socket, params, errors) do
    form_errors = for {field, msg} <- errors, field != :base, do: {field, {msg, []}}

    socket
    |> assign(params: params, base_error: errors[:base])
    |> assign(form: to_form(params, as: :vm, errors: form_errors))
  end

  defp load_hosts(socket) do
    hosts = Inventory.list_hosts()

    options =
      for h <- Enum.sort_by(hosts, &(&1.hostname || &1.uuid)) do
        label = (h.hostname || h.uuid) <> if(h.alive?, do: "", else: " (offline)")
        {label, h.uuid}
      end

    assign(socket,
      hosts: hosts,
      host_options: [{"Automatic (the scheduler chooses)", ""} | options]
    )
  end

  # What the chosen host can do. With "Automatic" nothing is known in advance, so
  # the answer is :unknown and the agent that gets the work has the last word.
  defp gate(hosts, params, feature) do
    case Enum.find(hosts, &(&1.uuid == params["host"])) do
      nil ->
        :unknown

      host ->
        type =
          if Enum.any?(host.connections, &(&1.connection_type == :system)),
            do: :system,
            else: :session

        Svmm.Capabilities.gate(host.capabilities, feature, type)
    end
  end

  defp session_only?(hosts, params) do
    case Enum.find(hosts, &(&1.uuid == params["host"])) do
      nil -> false
      host -> host.limited_visibility?
    end
  end

  # Options the chosen host cannot honour, refused before anything is sent.
  defp gate_errors(%{"tab" => "xml"}, _hosts), do: []

  defp gate_errors(params, hosts) do
    for {feature, field, wanted?} <- [
          {:uefi, :firmware, params["firmware"] == "uefi"},
          {:pxe, :source_kind, params["source_kind"] == "pxe"}
        ],
        wanted?,
        gate(hosts, params, feature) == :no do
      {field, Svmm.Capabilities.reason(feature)}
    end
  end

  # An option the chosen host cannot do stays visible but cannot be picked.
  defp uefi_option(:no),
    do: [key: "UEFI (not available on this host)", value: "uefi", disabled: true]

  defp uefi_option(_), do: {"UEFI", "uefi"}

  defp pxe_option(:no),
    do: [key: "Network boot (not available on this host)", value: "pxe", disabled: true]

  defp pxe_option(_), do: {"Network boot (PXE)", "pxe"}

  defp schedule_error(:no_host_available),
    do:
      "No host is available: every host is offline, has libvirt down or cannot run x86_64 or aarch64 guests."

  defp schedule_error(:insufficient_memory),
    do: "No host has enough free memory for this VM. Lower the memory or choose a host."

  defp schedule_error(:host_not_found), do: "That host no longer exists."
  defp schedule_error(:host_offline), do: "That host is offline."

  defp schedule_error(reason) when reason in [:not_connected, :no_transport],
    do: "The agent of that host is not connected."

  defp schedule_error(:invalid_params), do: "The request was refused as invalid."
  defp schedule_error(reason), do: "The VM was not created (#{inspect(reason)})."

  defp failure_text(%{status: :timeout}), do: "The agent did not answer in time."

  defp failure_text(%{result: result}) do
    code = result |> Map.get(:error_code) |> to_string() |> String.replace("_", " ")

    case Map.get(result, :message) do
      msg when msg in [nil, ""] -> code
      msg -> if code == "", do: msg, else: "#{code}: #{msg}"
    end
  end

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        locked?: assigns.command != nil,
        options?: assigns.params["tab"] != "xml",
        new_disk?: assigns.params["disk_kind"] in ~w(new_qcow2 new_raw),
        existing_disk?: assigns.params["disk_kind"] == "existing",
        session_only?: session_only?(assigns.hosts, assigns.params),
        uefi_gate: gate(assigns.hosts, assigns.params, :uefi),
        pxe_gate: gate(assigns.hosts, assigns.params, :pxe),
        iso?: assigns.params["source_kind"] == "iso"
      )

    ~H"""
    <Layouts.app flash={@flash} current_user={@current_user} active={:vms}>
      <.link navigate={~p"/vms"} class="text-sm text-base-content/60 hover:underline">&larr; VMs</.link>
      <.page_header
        title="Create VM"
        subtitle="Fill in the options, or paste libvirt XML. The scheduler picks the host unless you do."
      />

      <div role="tablist" class="mb-4 flex gap-2">
        <button
          type="button"
          role="tab"
          id="tab-options"
          phx-click="tab"
          phx-value-tab="options"
          aria-selected={to_string(@options?)}
          class={["rounded-md border px-3 py-1 text-sm", @options? && "border-primary bg-primary/10"]}
        >
          Options
        </button>
        <button
          type="button"
          role="tab"
          id="tab-xml"
          phx-click="tab"
          phx-value-tab="xml"
          aria-selected={to_string(!@options?)}
          class={["rounded-md border px-3 py-1 text-sm", !@options? && "border-primary bg-primary/10"]}
        >
          XML
        </button>
      </div>

      <p
        :if={@error}
        id="create-error"
        class="mb-4 rounded-lg border border-error/40 bg-error/10 px-4 py-2 text-sm"
      >
        {@error}
      </p>
      <p
        :if={@base_error}
        id="create-base-error"
        class="mb-4 rounded-lg border border-error/40 bg-error/10 px-4 py-2 text-sm"
      >
        {@base_error}
      </p>
      <div
        :if={@failure}
        id="create-failure"
        class="mb-4 rounded-lg border border-error/40 bg-error/10 px-4 py-2 text-sm"
      >
        <p>The agent could not create the VM: {@failure.text}</p>
        <p :if={@failure.existing}>
          The VM exists, though.
          <.link
            navigate={~p"/vms/#{@failure.existing.agent_id}/#{@failure.existing.uuid}"}
            class="underline"
          >
            Open it
          </.link>
        </p>
      </div>
      <p
        :if={@session_only?}
        id="session-only"
        class="mb-4 rounded-lg border border-warning/40 bg-warning/10 px-4 py-2 text-sm"
      >
        This host only has a session libvirt connection: the VM will belong to that user, and it
        gets no graphical console in SVMM, no network boot and no system networks.
      </p>
      <p
        :if={@locked?}
        id="create-pending"
        class="mb-4 animate-pulse rounded-lg border border-info/40 bg-info/10 px-4 py-2 text-sm"
      >
        Creating the VM&hellip;
      </p>

      <.form
        for={@form}
        id="create-vm-form"
        phx-change="validate"
        phx-submit="create"
        class="max-w-3xl"
      >
        <fieldset disabled={@locked?} class="space-y-2">
          <div :if={@options?} id="options-panel" class="grid gap-x-4 sm:grid-cols-2">
            <.input field={@form[:name]} label="Name" autocomplete="off" />
            <.input field={@form[:os_variant]} label="OS (optional, e.g. fedora40)" />
            <.input field={@form[:memory_mib]} type="number" min="64" label="Memory (MiB)" />
            <.input field={@form[:vcpus]} type="number" min="1" label="vCPUs" />
            <.input
              field={@form[:disk_kind]}
              type="select"
              label="Disk"
              options={[
                {"New disk (qcow2)", "new_qcow2"},
                {"New disk (raw)", "new_raw"},
                {"Existing image on the host", "existing"},
                {"No disk", "none"}
              ]}
            />
            <.input
              :if={@new_disk?}
              field={@form[:disk_size_gib]}
              type="number"
              min="1"
              label="Disk size (GiB)"
            />
            <.input :if={@new_disk?} field={@form[:pool]} label="Storage pool (default: default)" />
            <.input
              :if={@existing_disk?}
              field={@form[:disk_path]}
              label="Image path on the host"
              placeholder="/var/lib/libvirt/images/disk.qcow2"
            />
            <.input
              field={@form[:source_kind]}
              type="select"
              label="Installation source"
              options={[
                {"ISO image on the host", "iso"},
                pxe_option(@pxe_gate),
                {"None (boot from disk)", "none"}
              ]}
            />
            <.input
              :if={@iso?}
              field={@form[:source_path]}
              label="ISO path on the host"
              placeholder="/var/lib/libvirt/images/install.iso"
            />
            <.input
              field={@form[:firmware]}
              type="select"
              label="Firmware"
              options={[{"BIOS", "bios"}, uefi_option(@uefi_gate)]}
            />
            <.input field={@form[:network]} label="Network (default: default)" />
            <.input field={@form[:vnc]} type="checkbox" label="Graphical console (VNC)" />
            <.input field={@form[:serial]} type="checkbox" label="Serial console" />
          </div>

          <div :if={!@options?} id="xml-panel">
            <.input
              field={@form[:xml]}
              type="textarea"
              label="Libvirt domain XML"
              rows="18"
              class="w-full textarea font-mono text-xs"
              spellcheck="false"
            />
            <p class="text-xs text-base-content/60">
              Passed to libvirt as written. Disk images and networks in it must exist on the host.
            </p>
          </div>

          <div class="grid gap-x-4 sm:grid-cols-2">
            <.input field={@form[:host]} type="select" label="Host" options={@host_options} />
            <.input field={@form[:start]} type="checkbox" label="Start the VM after creating it" />
          </div>

          <button
            type="submit"
            id="create-vm"
            class="mt-2 rounded-md border border-primary bg-primary px-4 py-2 text-sm text-primary-content disabled:opacity-50"
          >
            Create VM
          </button>
        </fieldset>
      </.form>
    </Layouts.app>
    """
  end
end
