defmodule Svmm.Agents.PoolVolumesTest do
  use ExUnit.Case, async: false

  alias Svmm.Agents.{Event, Ingress, PoolVolumes}

  test "a report replaces what was known of that pool, per connection" do
    agent = "pv-#{System.unique_integer([:positive])}"
    other = agent <> "-other"
    now = DateTime.utc_now()

    Ingress.handle(%Event{
      kind: :pool_volumes,
      agent_id: agent,
      received_at: now,
      payload: %{
        pool: "images",
        truncated: true,
        volumes: [
          %{name: "a", path: "/i/a", format: "raw", capacity_bytes: 2, allocation_bytes: 1}
        ]
      }
    })

    assert %{volumes: [%{name: "a"}], truncated: true, reported_at: %DateTime{}} =
             PoolVolumes.get(agent, "images")

    assert PoolVolumes.get(agent, "iso") == nil
    assert PoolVolumes.get(other, "images") == nil

    :ok = PoolVolumes.put(agent, %{pool: "images", volumes: []})
    assert %{volumes: [], truncated: false} = PoolVolumes.get(agent, "images")

    :ok = PoolVolumes.delete(agent)
    assert PoolVolumes.get(agent, "images") == nil
  end
end
