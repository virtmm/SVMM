defmodule Svmm.NicSourcesTest do
  use ExUnit.Case, async: true

  alias Svmm.NicSources

  @res %{
    networks: [%{name: "default", bridge: "virbr0"}, %{name: "lab", bridge: ""}],
    interfaces: [%{name: "br0", kind: "bridge"}, %{name: "eth0", kind: "ethernet"}]
  }

  test "lists networks and bridges, including those of the networks" do
    assert %{networks: ["default", "lab"], bridges: ["br0", "virbr0"]} =
             NicSources.from_resources(@res)
  end

  test "checks a source against its type" do
    s = NicSources.from_resources(@res)
    assert :ok = NicSources.check(s, "network", "lab")
    assert {:error, _} = NicSources.check(s, "network", "br0")
    assert :ok = NicSources.check(s, "bridge", "br0")
    assert {:error, _} = NicSources.check(s, "bridge", "eth0")
    assert :ok = NicSources.check(s, "user", "anything")
    assert :ok = NicSources.check(s, "network", "")
  end

  test "a host that has not reported accepts anything" do
    assert :unknown = NicSources.for_agent("nobody")
    assert :ok = NicSources.check(:unknown, "bridge", "x")
  end
end
