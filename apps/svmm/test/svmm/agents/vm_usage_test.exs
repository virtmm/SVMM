defmodule Svmm.Agents.VmUsageTest do
  use ExUnit.Case, async: true

  alias Svmm.Agents.VmUsage

  @t0 ~U[2026-01-01 00:00:00.000000Z]

  defp agent, do: "usage-agent-#{System.unique_integer([:positive])}"

  defp sample(uuid, seconds, cpu_s, opts \\ []) do
    %{
      vm_uuid: uuid,
      observed_at: DateTime.add(@t0, seconds),
      vcpus: Keyword.get(opts, :vcpus, 2),
      cpu_time_ns: round(cpu_s * 1_000_000_000),
      memory_total_bytes: 1000,
      memory_used_bytes: Keyword.get(opts, :used, 400)
    }
  end

  test "the first sample has no CPU percentage, the second has" do
    a = agent()
    :ok = VmUsage.put_samples(a, [sample("v", 0, 10)], @t0)

    assert %{cpu_percent: nil, memory_used_bytes: 400, memory_total_bytes: 1000} =
             VmUsage.get(a, "v", @t0)

    # 2 vCPUs, 10 s apart, 5 s of CPU time used: 5 / (10 * 2) = 25 %.
    :ok = VmUsage.put_samples(a, [sample("v", 10, 15)], DateTime.add(@t0, 10))
    assert %{cpu_percent: pct} = VmUsage.get(a, "v", DateTime.add(@t0, 10))
    assert_in_delta pct, 25.0, 0.001
  end

  test "percentage is capped, and absent when the counter went back or time did not pass" do
    a = agent()
    VmUsage.put_samples(a, [sample("v", 0, 0)], @t0)
    VmUsage.put_samples(a, [sample("v", 1, 100)], @t0)
    assert VmUsage.get(a, "v", @t0).cpu_percent == 100.0

    # The VM restarted: the counter is lower.
    VmUsage.put_samples(a, [sample("v", 2, 1)], @t0)
    assert VmUsage.get(a, "v", @t0).cpu_percent == nil

    # Same instant twice.
    VmUsage.put_samples(a, [sample("v", 2, 2)], @t0)
    assert VmUsage.get(a, "v", @t0).cpu_percent == nil
  end

  test "memory used can be unknown" do
    a = agent()
    VmUsage.put_samples(a, [sample("v", 0, 0, used: nil)], @t0)
    assert %{memory_used_bytes: nil, memory_total_bytes: 1000} = VmUsage.get(a, "v", @t0)
  end

  test "a VM missing from the next report is dropped, other agents are untouched" do
    a = agent()
    b = agent()
    VmUsage.put_samples(a, [sample("one", 0, 0), sample("two", 0, 0)], @t0)
    VmUsage.put_samples(b, [sample("one", 0, 0)], @t0)

    VmUsage.put_samples(a, [sample("one", 10, 1)], @t0)
    assert VmUsage.get(a, "one", @t0)
    assert VmUsage.get(a, "two", @t0) == nil
    assert VmUsage.get(b, "one", @t0)

    VmUsage.put_samples(a, [], @t0)
    assert VmUsage.get(a, "one", @t0) == nil
  end

  test "stale entries read as absent" do
    a = agent()
    VmUsage.put_samples(a, [sample("v", 0, 0)], @t0)
    assert VmUsage.get(a, "v", DateTime.add(@t0, VmUsage.stale_after()))
    assert VmUsage.get(a, "v", DateTime.add(@t0, VmUsage.stale_after() + 1)) == nil
  end

  test "delete forgets a VM and a missing timestamp falls back to the receive time" do
    a = agent()
    VmUsage.put_samples(a, [%{sample("v", 0, 0) | observed_at: nil}], @t0)
    assert %{observed_at: @t0} = VmUsage.get(a, "v", @t0)
    VmUsage.delete(a, "v")
    assert VmUsage.get(a, "v", @t0) == nil
    assert VmUsage.cpu_percent(nil, sample("v", 0, 0)) == nil
  end
end
