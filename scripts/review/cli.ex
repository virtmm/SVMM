defmodule Svmm.Review.CLI do
  @moduledoc """
  The `mix review.boundaries` and `mix review.design` commands (aliases in the root `mix.exs`).
  Kept under `scripts/review/` because the umbrella root has no `lib/`, and the tooling must not
  become part of the release.

      mix review.boundaries           # rewrite .review/boundaries.json when structure changed
      mix review.boundaries --check   # fail when it is missing or stale
      mix review.design --check       # validate .review/design.json and .review/changes/*.json
  """

  alias Svmm.Review.{BoundaryGenerator, Design}

  def boundaries(args) do
    {opts, _, _} = OptionParser.parse(args, strict: [check: :boolean])
    root = git(~w(rev-parse --show-toplevel)) || File.cwd!()
    path = Path.join(root, ".review/boundaries.json")

    contract =
      BoundaryGenerator.build(root, File.cwd!(),
        repository: repository(),
        sha: git(~w(rev-parse HEAD)),
        branch: git(~w(rev-parse --abbrev-ref HEAD))
      )

    existing = read(path)

    cond do
      not BoundaryGenerator.stale?(existing, contract) ->
        Mix.shell().info(".review/boundaries.json is up to date")

      opts[:check] ->
        Mix.raise(".review/boundaries.json is missing or stale, run: mix review.boundaries")

      true ->
        File.mkdir_p!(Path.dirname(path))
        File.write!(path, Jason.encode!(contract, pretty: true) <> "\n")

        Mix.shell().info(
          "Wrote #{Path.relative_to_cwd(path)} (#{length(contract["components"])} components, " <>
            "#{length(contract["relationships"])} relationships). Stage it with your commit."
        )
    end
  end

  defp read(path) do
    with {:ok, json} <- File.read(path),
         {:ok, decoded} <- Jason.decode(json),
         do: decoded,
         else: (_ -> nil)
  end

  defp repository do
    case git(~w(config --get remote.origin.url)) do
      nil ->
        nil

      url ->
        url
        |> String.replace(~r/\.git$/, "")
        |> String.split(~r{[:/]})
        |> Enum.take(-2)
        |> Enum.join("/")
    end
  end

  defp git(args) do
    case System.cmd("git", args, stderr_to_stdout: true) do
      {out, 0} -> String.trim(out)
      _ -> nil
    end
  rescue
    _ -> nil
  end

  def design(args) do
    {opts, _, _} = OptionParser.parse(args, strict: [check: :boolean])
    dir = Path.join(root(), ".review")

    case Design.check_dir(dir) do
      {:error, :no_design} ->
        report(opts, ".review/design.json not found. See docs/12-design-context.md.")

      {:ok, []} ->
        Mix.shell().info("design context is consistent")

      {:ok, problems} ->
        Enum.each(problems, &Mix.shell().error("design: #{&1.message}"))
        report(opts, "#{length(problems)} design problem(s)")
    end
  end

  defp report(opts, message) do
    if opts[:check], do: Mix.raise(message), else: Mix.shell().info(message)
  end

  defp root do
    case System.cmd("git", ["rev-parse", "--show-toplevel"], stderr_to_stdout: true) do
      {out, 0} -> String.trim(out)
      _ -> File.cwd!()
    end
  rescue
    _ -> File.cwd!()
  end
end
