defmodule Svmm.StartupTest do
  use ExUnit.Case, async: true

  alias Svmm.Startup

  defp text(config), do: config |> Startup.summary() |> Enum.join("\n")

  test "reports role, data folder and gRPC port for a primary" do
    out =
      text(%{"NODE_ROLE" => "primary", "EKV_DATA_DIR" => "/var/lib/svmm", "GRPC_PORT" => "6000"})

    assert out =~ "Server role:      primary"
    assert out =~ "Data folder:      /var/lib/svmm"
    assert out =~ "0.0.0.0:6000"
    assert out =~ "server-to-server"
  end

  test "a replica does not listen for agents or HTTP and shows the primary" do
    out = text(%{"NODE_ROLE" => "replica", "DNS_CLUSTER_QUERY" => "10.0.0.1"})

    assert out =~ "Server role:      replica"
    assert out =~ "Replicating from: 10.0.0.1"
    assert out =~ "gRPC (agents):    not listening (replica)"
    assert out =~ "HTTP (web/API):   not listening (replica)"
  end

  test "reports disabled gRPC and never prints the cookie" do
    out = text(%{"GRPC_ENABLED" => "false", "ERLANG_COOKIE" => "s3cret"})

    assert out =~ "disabled (GRPC_ENABLED=false)"
    refute out =~ "s3cret"
  end

  test "states where the configuration came from" do
    assert text(%{}) =~ "Configuration:"
  end
end
