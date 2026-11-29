defmodule Svmm.Agents.LivenessTest do
  use ExUnit.Case, async: true

  alias Svmm.Agents.Liveness

  test "threshold is three 30s heartbeats by default" do
    assert Liveness.threshold_seconds() == 90
  end

  test "alive just inside the threshold, offline at it" do
    now = ~U[2026-01-01 00:10:00Z]
    assert Liveness.alive?(DateTime.add(now, -89, :second), now)
    refute Liveness.alive?(DateTime.add(now, -90, :second), now)
  end

  test "never seen is not alive" do
    refute Liveness.alive?(nil, DateTime.utc_now())
  end
end
