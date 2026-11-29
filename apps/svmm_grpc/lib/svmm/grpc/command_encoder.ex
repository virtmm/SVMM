defmodule Svmm.Grpc.CommandEncoder do
  @moduledoc """
  Turns a `Svmm.Agents.Command` into the CloudEvent sent on the agent's stream.

  The command id becomes the CloudEvent id; the agent answers with it as the
  result's `correlationid`.
  """

  alias Io.Cloudevents.V1.CloudEvent
  alias Svmm.Agents.Command
  alias SvmmProto.Events

  @spec to_cloud_event(Command.t()) :: {:ok, CloudEvent.t()} | {:error, :unsupported_action}
  def to_cloud_event(%Command{id: id, action: :ping, params: params}),
    do: {:ok, Events.new_ping(id, Map.get(params, :echo, ""))}

  def to_cloud_event(%Command{id: id, action: :start_vm, params: %{vm_uuid: uuid}}),
    do: {:ok, Events.new_start_vm(id, uuid)}

  def to_cloud_event(%Command{id: id, action: :stop_vm, params: %{vm_uuid: uuid} = params}),
    do: {:ok, Events.new_stop_vm(id, uuid, Map.get(params, :force, false))}

  def to_cloud_event(%Command{id: id, action: :full_refresh}),
    do: {:ok, Events.new_full_refresh(id)}

  def to_cloud_event(%Command{}), do: {:error, :unsupported_action}
end
