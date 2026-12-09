defmodule Svmm.Workloads do
  @moduledoc """
  Which VMs SVMM manages: the **origin** of a VM.

  A VM is `managed` when SVMM created it or an operator adopted it, and `external` when it was
  found on a host without either (made with `virsh`, restored from a backup, made by another
  tool). Today the origin only labels the VM; the cluster management modes (design §23.9) build
  on it.

  The records are kept in EKV at `workloads/<vm_uuid>`, apart from the topology, which only holds
  what the hosts reported: `%{source: :created | :adopted, agent_id, at, by}`. A VM that SVMM
  builds also carries a marker in its domain XML (`<svmm:origin>created</svmm:origin>` in SVMM's
  metadata namespace), so it is still recognised if these records are lost. A VM copied by
  hand from such an XML carries the marker too: the marker is a hint, the record is the proof.
  """

  @ekv :svmm_cluster
  @prefix "workloads/"
  @marker ~r{xmlns:\w+=["']https://svmm\.io/xmlns/vm/1["'].*?origin>\s*created\s*<}s

  @type source :: :created | :adopted
  @type origin :: {:managed, :created | :adopted | :marker} | :external

  @doc "Records that SVMM manages a VM."
  @spec mark(String.t(), source(), keyword()) :: :ok
  def mark(vm_uuid, source, opts \\ [])
      when is_binary(vm_uuid) and source in [:created, :adopted] do
    entry = %{
      source: source,
      agent_id: opts[:agent_id],
      by: opts[:by],
      via: opts[:via],
      at: DateTime.utc_now()
    }

    EKV.put(@ekv, @prefix <> vm_uuid, entry)
  end

  @doc "Forgets a VM (it was deleted)."
  @spec unmark(String.t()) :: :ok
  def unmark(vm_uuid), do: EKV.delete(@ekv, @prefix <> vm_uuid)

  @doc "The record of a VM, or `nil`."
  @spec get(String.t()) :: map() | nil
  def get(vm_uuid), do: EKV.get(@ekv, @prefix <> vm_uuid)

  @doc "Every record, as `%{vm_uuid => record}`."
  @spec all() :: %{String.t() => map()}
  def all do
    @ekv
    |> EKV.scan(@prefix)
    |> Map.new(fn {key, value, _vsn} -> {String.replace_prefix(key, @prefix, ""), value} end)
  end

  @doc """
  The origin of a VM given the records (`all/0`) and its XML: `{:managed, source}` or `:external`.
  """
  @spec origin(String.t(), String.t() | nil, %{String.t() => map()}) :: origin()
  def origin(vm_uuid, xml, records) do
    case Map.get(records, vm_uuid) do
      %{source: source} -> {:managed, source}
      nil -> if marker?(xml), do: {:managed, :marker}, else: :external
    end
  end

  @doc "Whether the domain XML carries the marker of a VM SVMM built."
  @spec marker?(String.t() | nil) :: boolean()
  def marker?(xml) when is_binary(xml), do: Regex.match?(@marker, xml)
  def marker?(_xml), do: false
end
