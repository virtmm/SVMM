defmodule Svmm.Agents.Liveness do
  @moduledoc """
  Decides whether an agent connection is alive.

  A connection is alive when its `last_seen` is younger than
  `heartbeat_interval * multiplier` (30 s * 3 = 90 s by default). Liveness is
  judged from `last_seen`, never from an open stream.

  Configure with `config :svmm, heartbeat_interval_s: 30, liveness_multiplier: 3`.
  """

  @default_interval_s 30
  @default_multiplier 3

  @doc "Seconds after which a silent connection is considered offline."
  @spec threshold_seconds() :: pos_integer()
  def threshold_seconds do
    Application.get_env(:svmm, :heartbeat_interval_s, @default_interval_s) *
      Application.get_env(:svmm, :liveness_multiplier, @default_multiplier)
  end

  @doc "True when `last_seen` is within the liveness threshold of `now`."
  @spec alive?(DateTime.t() | nil, DateTime.t()) :: boolean()
  def alive?(nil, _now), do: false

  def alive?(%DateTime{} = last_seen, %DateTime{} = now) do
    DateTime.diff(now, last_seen, :second) < threshold_seconds()
  end
end
