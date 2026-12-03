defmodule Svmm.Agents.VmUsage do
  @moduledoc """
  Runtime layer: how much CPU and memory each running VM uses, in memory only.

  Agents report counters every few seconds (`:vm_usage` events). This module keeps the
  latest sample of each VM and turns two consecutive samples into a CPU percentage, the
  way Cockpit does: the CPU time all vCPUs used between the samples, as a share of
  what the vCPUs could have used in that wall-clock time. The first sample of a VM has
  no percentage yet, and neither has one after a restart of the VM (the counter went
  back).

  A VM with no sample in the latest report is not running, so its usage is dropped.
  An entry nobody refreshed for `stale_after/0` seconds reads as absent (the agent is
  gone or stopped reporting), so the UI never shows old numbers as current.

  Usage is never persisted: it is meaningless after a restart.
  """
  @table __MODULE__
  @stale_after 60

  @type usage :: %{
          cpu_percent: float() | nil,
          vcpus: non_neg_integer(),
          memory_total_bytes: non_neg_integer(),
          memory_used_bytes: non_neg_integer() | nil,
          observed_at: DateTime.t()
        }

  @doc "Seconds after which an entry that was not refreshed is ignored."
  @spec stale_after() :: pos_integer()
  def stale_after, do: @stale_after

  @doc """
  Stores the samples of one agent's report and forgets the VMs of that agent that are
  not in it. `samples` are `%{vm_uuid, observed_at, vcpus, cpu_time_ns, memory_total_bytes,
  memory_used_bytes}` (`memory_used_bytes` is `nil` when the guest does not tell).
  """
  @spec put_samples(String.t(), [map()], DateTime.t()) :: :ok
  def put_samples(agent_id, samples, now \\ DateTime.utc_now()) do
    seen = MapSet.new(samples, & &1.vm_uuid)

    for {{^agent_id, uuid} = key, _entry} <- :ets.tab2list(@table),
        not MapSet.member?(seen, uuid),
        do: :ets.delete(@table, key)

    for sample <- samples, is_binary(sample.vm_uuid), sample.vm_uuid != "" do
      key = {agent_id, sample.vm_uuid}
      previous = lookup(key)
      :ets.insert(@table, {key, entry(sample, previous, now)})
    end

    :ok
  end

  @doc "The latest usage of a VM, or `nil` when it is not running or not reported lately."
  @spec get(String.t(), String.t(), DateTime.t()) :: usage() | nil
  def get(agent_id, vm_uuid, now \\ DateTime.utc_now()) do
    case lookup({agent_id, vm_uuid}) do
      %{received_at: at} = entry ->
        if DateTime.diff(now, at) <= @stale_after, do: Map.delete(entry, :received_at), else: nil

      nil ->
        nil
    end
  end

  @spec delete(String.t(), String.t()) :: :ok
  def delete(agent_id, vm_uuid) do
    :ets.delete(@table, {agent_id, vm_uuid})
    :ok
  end

  @doc false
  @spec cpu_percent(map() | nil, map()) :: float() | nil
  def cpu_percent(nil, _sample), do: nil

  def cpu_percent(previous, sample) do
    wall_ns = DateTime.diff(sample.observed_at, previous.observed_at, :nanosecond)
    cpu_ns = sample.cpu_time_ns - previous.cpu_time_ns

    if wall_ns > 0 and cpu_ns >= 0 and sample.vcpus > 0 do
      min(100.0, 100.0 * cpu_ns / (wall_ns * sample.vcpus))
    end
  end

  defp entry(sample, previous, now) do
    observed_at = sample.observed_at || now
    sample = %{sample | observed_at: observed_at}

    %{
      cpu_percent: cpu_percent(previous, sample),
      cpu_time_ns: sample.cpu_time_ns,
      vcpus: sample.vcpus,
      memory_total_bytes: sample.memory_total_bytes,
      memory_used_bytes: sample.memory_used_bytes,
      observed_at: observed_at,
      received_at: now
    }
  end

  defp lookup(key) do
    case :ets.lookup(@table, key) do
      [{_key, entry}] -> entry
      [] -> nil
    end
  rescue
    ArgumentError -> nil
  end
end
