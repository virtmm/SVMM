defmodule SvmmWeb.VmLive.ConsoleToolbar do
  @moduledoc """
  The toolbar of the VNC console: special keys the browser would keep for itself, full
  screen, scaling and picture quality. It holds no state on the server; the console hook
  (`assets/js/vnc_console.js`) wires the controls by their `data-*` attributes.
  """
  use Phoenix.Component

  @keys [
    {"ctrl-alt-backspace", "Ctrl+Alt+Backspace"},
    {"alt-tab", "Alt+Tab"},
    {"alt-f4", "Alt+F4"},
    {"ctrl-esc", "Ctrl+Esc"},
    {"super", "Super (Windows) key"},
    {"print", "Print Screen"},
    {"ctrl-alt-f1", "Ctrl+Alt+F1"},
    {"ctrl-alt-f2", "Ctrl+Alt+F2"},
    {"ctrl-alt-f3", "Ctrl+Alt+F3"},
    {"ctrl-alt-f7", "Ctrl+Alt+F7"}
  ]

  @doc "The toolbar; render it inside the element that has the console hook."
  def console_toolbar(assigns) do
    assigns = assign(assigns, :keys, @keys)

    ~H"""
    <div
      id="console-toolbar"
      data-console-toolbar
      class="flex flex-wrap items-center gap-2 border-b border-base-300 bg-base-200 px-2 py-1 text-xs text-base-content"
    >
      <button
        type="button"
        id="console-ctrl-alt-del"
        data-ctrl-alt-del
        class="rounded-md border border-base-300 px-2 py-1 hover:bg-base-300"
      >
        Ctrl+Alt+Del
      </button>
      <select
        id="console-keys"
        data-keys
        aria-label="Send a key combination"
        class="rounded-md border border-base-300 bg-base-100 px-1 py-1"
      >
        <option value="">Send key…</option>
        <option :for={{value, label} <- @keys} value={value}>{label}</option>
      </select>
      <label class="flex items-center gap-1">
        Size
        <select
          id="console-scale"
          data-scale
          class="rounded-md border border-base-300 bg-base-100 px-1 py-1"
        >
          <option value="fit">Fit the window</option>
          <option value="native">Real size (scroll)</option>
          <option value="resize">Resize the guest (needs guest support)</option>
        </select>
      </label>
      <label class="flex items-center gap-1">
        Quality
        <select
          id="console-quality"
          data-quality
          class="rounded-md border border-base-300 bg-base-100 px-1 py-1"
        >
          <option value="low">Low (slow links)</option>
          <option value="medium">Medium</option>
          <option value="high">High</option>
        </select>
      </label>
      <button
        type="button"
        id="console-fullscreen"
        data-fullscreen
        class="ml-auto rounded-md border border-base-300 px-2 py-1 hover:bg-base-300"
      >
        Full screen
      </button>
    </div>
    """
  end
end
