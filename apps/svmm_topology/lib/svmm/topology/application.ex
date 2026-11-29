defmodule Svmm.Topology.Application do
  @moduledoc false
  use Application

  @impl true
  def start(_type, _args) do
    # Own PubSub so the topology layer does not depend on the rest of the system.
    Supervisor.start_link([{Phoenix.PubSub, name: Svmm.Topology.PubSub}],
      strategy: :one_for_one,
      name: Svmm.Topology.Supervisor
    )
  end
end
