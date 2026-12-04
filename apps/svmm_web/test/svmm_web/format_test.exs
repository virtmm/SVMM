defmodule SvmmWeb.FormatTest do
  use ExUnit.Case, async: true

  alias SvmmWeb.Format

  test "agent_version marks releases and leaves commit builds as they are" do
    assert Format.agent_version("0.3.0") == "v0.3.0"
    assert Format.agent_version("v0.3.0-4-g7b770dd") == "v0.3.0-4-g7b770dd"
    assert Format.agent_version("7b770dd-dirty") == "7b770dd-dirty"
    assert Format.agent_version("dev") == "dev"
    assert Format.agent_version("") == "unknown"
    assert Format.agent_version(nil) == "unknown"
  end
end
