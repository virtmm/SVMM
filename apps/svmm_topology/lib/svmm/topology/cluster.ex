defmodule Svmm.Topology.Cluster do
  @moduledoc "An operator-defined group of hosts."
  @enforce_keys [:id, :name]
  defstruct [:id, :name, :created_at]

  @type t :: %__MODULE__{id: String.t(), name: String.t(), created_at: DateTime.t() | nil}
end
