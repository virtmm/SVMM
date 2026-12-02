defmodule SvmmWeb.SchedulerBoundaryTest do
  use ExUnit.Case, async: true

  # Actions go through the scheduler, which decides where they run. The web app
  # must not dispatch to an agent itself.
  test "the web app never calls Svmm.Agents.command directly" do
    offenders =
      "lib/**/*.{ex,heex}"
      |> Path.wildcard()
      |> Enum.filter(fn path -> File.read!(path) =~ ~r/Agents\.command\(/ end)

    assert offenders == []
  end
end
