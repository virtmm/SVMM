defmodule SvmmWeb.InventoryComponents do
  @moduledoc "Small building blocks shared by the inventory pages."
  use Phoenix.Component

  alias SvmmWeb.Format

  attr :title, :string, required: true
  attr :subtitle, :string, default: nil
  slot :actions

  def page_header(assigns) do
    ~H"""
    <div class="mb-6 flex flex-wrap items-end justify-between gap-4">
      <div>
        <h1 class="text-2xl font-semibold tracking-tight">{@title}</h1>
        <p :if={@subtitle} class="mt-1 text-sm text-base-content/60">{@subtitle}</p>
      </div>
      <div class="flex items-center gap-2">{render_slot(@actions)}</div>
    </div>
    """
  end

  attr :label, :string, required: true
  attr :value, :any, required: true
  attr :hint, :string, default: nil
  attr :id, :string, default: nil

  def stat(assigns) do
    ~H"""
    <div id={@id} class="rounded-xl border border-base-300 bg-base-100 p-4">
      <div class="text-xs font-medium uppercase tracking-wide text-base-content/50">{@label}</div>
      <div class="mt-1 text-2xl font-semibold tabular-nums">{@value}</div>
      <div :if={@hint} class="mt-0.5 text-xs text-base-content/50">{@hint}</div>
    </div>
    """
  end

  attr :alive, :boolean, required: true
  attr :class, :string, default: nil

  def alive_badge(assigns) do
    ~H"""
    <span
      class={[
        "inline-flex items-center gap-1.5 rounded-full px-2 py-0.5 text-xs font-medium",
        @alive && "bg-success/15 text-success",
        !@alive && "bg-base-300/60 text-base-content/60",
        @class
      ]}
      data-alive={to_string(@alive)}
    >
      <span class={["size-1.5 rounded-full", (@alive && "bg-success") || "bg-base-content/40"]} />
      {if @alive, do: "alive", else: "offline"}
    </span>
    """
  end

  attr :state, :atom, required: true

  def state_badge(assigns) do
    ~H"""
    <span class={[
      "inline-flex items-center rounded-full px-2 py-0.5 text-xs font-medium",
      state_class(@state)
    ]}>
      {Format.state_label(@state)}
    </span>
    """
  end

  attr :type, :atom, required: true
  attr :user, :string, default: nil

  def connection_badge(assigns) do
    ~H"""
    <span class="inline-flex items-center rounded-md border border-base-300 px-1.5 py-0.5 text-xs">
      {Format.connection_label(@type)}<span :if={@user not in [nil, ""]} class="text-base-content/50">&nbsp;({@user})</span>
    </span>
    """
  end

  attr :message, :string, required: true
  attr :id, :string, default: nil

  def empty_state(assigns) do
    ~H"""
    <div
      id={@id}
      class="rounded-xl border border-dashed border-base-300 px-6 py-10 text-center text-sm text-base-content/60"
    >
      {@message}
    </div>
    """
  end

  defp state_class(:running), do: "bg-success/15 text-success"
  defp state_class(:paused), do: "bg-warning/20 text-warning"
  defp state_class(:blocked), do: "bg-warning/20 text-warning"
  defp state_class(:crashed), do: "bg-error/15 text-error"
  defp state_class(:unknown_host_offline), do: "bg-base-300/60 text-base-content/50 italic"
  defp state_class(_), do: "bg-base-300/60 text-base-content/70"
end
