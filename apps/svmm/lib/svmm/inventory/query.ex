defmodule Svmm.Inventory.Query do
  @moduledoc """
  Filtering and sorting of the host and VM views returned by `Svmm.Inventory`.

  Pure functions with no knowledge of any front end, so the web UI and any other
  client (a future REST API, a CLI) share the same behaviour. Parameters come in as
  string-keyed maps, as they do from a query string; unknown keys are ignored and
  invalid values fall back to the defaults.

  Filters:

    * hosts: `"cluster"`, `"state"` (`"alive"` | `"offline"`), `"q"`
    * VMs: `"cluster"`, `"host"` (host UUID), `"state"` (an effective state name), `"q"`, `"origin"` (`managed` or `external`)

  `"cluster"` is a cluster id or `"unassigned"`; `"q"` is a case-insensitive
  substring of the name, UUID, IP address or MAC. An empty string means no filter.
  """

  alias Svmm.Inventory

  @vm_sorts ~w(name state host cluster vcpus memory)
  @default_sort {"name", :asc}

  @type filters :: %{optional(String.t()) => String.t()}
  @type sort :: {String.t(), :asc | :desc}

  @doc "Columns the VM list can be sorted by."
  @spec vm_sorts() :: [String.t()]
  def vm_sorts, do: @vm_sorts

  @doc ~S|Normalizes host filter params into `%{"cluster", "state", "q"}`.|
  @spec host_filters(map()) :: filters()
  def host_filters(params), do: take(params, ~w(cluster state q))

  @doc ~S|Normalizes VM filter params into `%{"cluster", "host", "state", "q", "origin"}`.|
  @spec vm_filters(map()) :: filters()
  def vm_filters(params), do: take(params, ~w(cluster host state q origin))

  @doc ~S|Reads `"sort"` and `"dir"` from params; anything invalid gives the default (name, ascending).|
  @spec vm_sort(map()) :: sort()
  def vm_sort(params) do
    case {fetch(params, "sort"), fetch(params, "dir")} do
      {col, "asc"} when col in @vm_sorts -> {col, :asc}
      {col, "desc"} when col in @vm_sorts -> {col, :desc}
      _ -> @default_sort
    end
  end

  @doc "Filters host views and sorts them by display name."
  @spec hosts([Inventory.host_view()], filters()) :: [Inventory.host_view()]
  def hosts(views, filters) do
    views
    |> Enum.filter(&host_matches?(&1, filters))
    |> Enum.sort_by(&String.downcase(host_label(&1)))
  end

  @doc "Filters VM views and sorts them."
  @spec vms([Inventory.vm_view()], filters(), sort()) :: [Inventory.vm_view()]
  def vms(views, filters, {col, dir} \\ @default_sort) do
    views
    |> Enum.filter(&vm_matches?(&1, filters))
    |> Enum.sort_by(&vm_sort_key(&1, col), dir)
  end

  # --- Matching ---

  defp host_matches?(host, filters) do
    cluster_ok?(host, filters) and
      state_ok?(host, filters) and
      text_ok?([host.uuid, host.hostname], filters)
  end

  defp vm_matches?(vm, filters) do
    host = get(filters, "host")

    cluster_ok?(vm, filters) and
      (host == "" or vm.host_uuid == host) and
      vm_state_ok?(vm, filters) and
      origin_ok?(vm, filters) and
      (text_ok?([vm.uuid, vm.name], filters) or address_ok?(vm, filters))
  end

  defp cluster_ok?(item, filters) do
    case get(filters, "cluster") do
      "" -> true
      "unassigned" -> item.cluster_id == nil
      id -> item.cluster_id == id
    end
  end

  defp state_ok?(host, filters) do
    case get(filters, "state") do
      "alive" -> host.alive?
      "offline" -> not host.alive?
      _ -> true
    end
  end

  defp origin_ok?(vm, filters) do
    case get(filters, "origin") do
      "" -> true
      origin -> Atom.to_string(Map.get(vm, :origin, :external)) == origin
    end
  end

  defp vm_state_ok?(vm, filters) do
    case get(filters, "state") do
      "" -> true
      state -> Atom.to_string(vm.effective_state) == state
    end
  end

  # The search also finds a VM by an IP address (as the guest reported it) or a MAC of its NICs.
  # Only looked up when something is searched for.
  defp address_ok?(vm, filters) do
    q = filters |> get("q") |> String.trim() |> String.downcase()

    q != "" and
      Enum.any?(vm_addresses(vm), &String.contains?(String.downcase(&1), q))
  end

  defp vm_addresses(vm) do
    macs =
      case Svmm.VmDevices.parse(vm[:xml] || "") do
        {:ok, %{interfaces: nics}} -> for n <- nics, n.mac not in [nil, ""], do: n.mac
        _ -> []
      end

    Svmm.Agents.VmAddresses.ips(vm[:agent_id], vm.uuid) ++ macs
  end

  defp text_ok?(fields, filters) do
    q = filters |> get("q") |> String.trim() |> String.downcase()
    q == "" or Enum.any?(fields, &String.contains?(String.downcase(&1 || ""), q))
  end

  # --- Sorting ---

  defp vm_sort_key(vm, "name"), do: String.downcase(vm.name)
  defp vm_sort_key(vm, "state"), do: Atom.to_string(vm.effective_state)
  defp vm_sort_key(vm, "host"), do: String.downcase(vm.host_name || "")
  defp vm_sort_key(vm, "cluster"), do: String.downcase(vm.cluster_name)
  defp vm_sort_key(vm, "vcpus"), do: vm.vcpus
  defp vm_sort_key(vm, "memory"), do: vm.memory_bytes

  defp host_label(%{hostname: name}) when name not in [nil, ""], do: name
  defp host_label(%{uuid: uuid}), do: uuid

  # --- Params ---

  defp take(params, keys), do: Map.new(keys, &{&1, fetch(params, &1)})

  # A missing or non-string value means "no filter".
  defp fetch(params, key) do
    case Map.get(params, key) do
      value when is_binary(value) -> value
      _ -> ""
    end
  end

  defp get(filters, key), do: Map.get(filters, key, "")
end
