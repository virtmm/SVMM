defmodule Svmm.Review.BoundaryGenerator do
  @moduledoc """
  Builds the `.review/boundaries.json` baseline of an Elixir project by parsing its source.

  Components are modules (`module`, `liveview`, `controller`) and their public functions
  (`Mod.fun/arity`, with the `@spec` return type as `current_type`). Relationships are
  `depends_on` links from a module to every other project module it references. LiveView
  callbacks (`mount/3`, `render/1`, ...) are implementation details, not boundaries.

  The output is deterministic so it can be regenerated on every commit without noise; use
  `stale?/2` to compare ignoring `commit_sha`, `branch` and `generated_at`.
  """

  @callbacks [:mount, :render, :handle_event, :handle_info, :handle_async, :handle_params]
  @otp_noise [:child_spec, :init, :start_link, :perform, :up, :down, :change, :call]

  @type contract :: %{String.t() => term()}

  @doc """
  Parses every `lib/**/*.ex` under `app_dir`, and `apps/*/lib/**/*.ex` for an umbrella project. File paths in the result are relative to `root`
  (the git repository root). Options: `:repository`, `:sha`, `:branch`.
  """
  @spec build(Path.t(), Path.t(), keyword()) :: contract()
  def build(root, app_dir, opts) do
    modules =
      ["lib/**/*.ex", "apps/*/lib/**/*.ex"]
      |> Enum.flat_map(&Path.wildcard(Path.join(app_dir, &1)))
      |> Enum.uniq()
      |> Enum.sort()
      |> Enum.flat_map(&parse_file(&1, root))

    %{
      "version" => "1.0.0",
      "repository" => opts[:repository],
      "branch" => opts[:branch],
      "commit_sha" => opts[:sha],
      "generated_at" => DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601(),
      "components" => Enum.flat_map(modules, &components/1),
      "relationships" => relationships(modules)
    }
  end

  @doc "True when components or relationships differ (metadata is ignored)."
  @spec stale?(contract() | nil, contract()) :: boolean()
  def stale?(nil, _new), do: true

  def stale?(old, new),
    do: old["components"] != new["components"] or old["relationships"] != new["relationships"]

  # ── parsing ────────────────────────────────────────────────────────────────

  defp parse_file(file, root) do
    case file |> File.read!() |> Code.string_to_quoted() do
      {:ok, ast} ->
        for {:defmodule, _, [{:__aliases__, _, parts}, [do: body]]} <- [ast] do
          statements = List.wrap(block(body))

          %{
            name: Enum.join(parts, "."),
            file: Path.relative_to(file, root),
            defs: public_defs(statements),
            specs: specs(statements),
            refs: references(ast)
          }
        end

      {:error, _} ->
        []
    end
  end

  defp block({:__block__, _, statements}), do: statements
  defp block(single), do: [single]

  defp specs(statements) do
    for {:@, _, [{:spec, _, [{:"::", _, [{f, _, args}, ret]}]}]} <- statements, into: %{} do
      {{f, length(args || [])}, Macro.to_string(ret)}
    end
  end

  defp public_defs(statements) do
    for {:def, _, [head | _]} <- statements, reduce: [] do
      acc ->
        {name, args} = head_parts(head)
        defaults = Enum.count(args, &match?({:\\, _, _}, &1))
        arity = length(args)
        Enum.uniq(acc ++ for(a <- (arity - defaults)..arity//1, do: {name, a}))
    end
    |> Enum.reject(fn {name, _} -> String.starts_with?(to_string(name), "__") end)
  end

  defp head_parts({:when, _, [inner | _]}), do: head_parts(inner)
  defp head_parts({name, _, args}), do: {name, args || []}

  defp references(ast) do
    {_, refs} =
      Macro.prewalk(ast, [], fn
        {:__aliases__, _, parts} = node, acc ->
          # `__MODULE__.Child` has a non-atom first part: not a resolvable reference
          if Enum.all?(parts, &is_atom/1),
            do: {node, [Enum.join(parts, ".") | acc]},
            else: {node, acc}

        node, acc ->
          {node, acc}
      end)

    Enum.uniq(refs)
  end

  # ── contract ──────────────────────────────────────────────────────────────

  defp components(module) do
    type = module_type(module.name)

    functions =
      for {name, arity} <- module.defs, boundary?(type, name) do
        %{
          "id" => "#{module.name}.#{name}/#{arity}",
          "language" => "elixir",
          "type" => "function",
          "status" => "unchanged",
          "file" => module.file
        }
        |> put_spec(module.specs[{name, arity}])
      end

    [
      %{
        "id" => module.name,
        "language" => "elixir",
        "type" => type,
        "status" => "unchanged",
        "file" => module.file
      }
      | functions
    ]
  end

  defp put_spec(component, nil), do: component
  defp put_spec(component, ret), do: Map.put(component, "current_type", ret)

  defp module_type(name) do
    cond do
      String.contains?(name, "Live") -> "liveview"
      String.contains?(name, "Controller") -> "controller"
      true -> "module"
    end
  end

  defp boundary?("liveview", name), do: name not in @callbacks and name not in @otp_noise

  defp boundary?(_type, name),
    do: name not in [:child_spec, :start_link, :init, :up, :down, :change]

  defp relationships(modules) do
    names = Enum.map(modules, & &1.name)
    known = MapSet.new(names)

    for module <- modules,
        ref <- module.refs,
        target = resolve(ref, module.name, names, known),
        uniq: true do
      %{"source" => module.name, "target" => target, "type" => "depends_on"}
    end
  end

  # An alias like `Store` resolves to the one project module whose name ends with `.Store`.
  defp resolve(ref, self, names, known) do
    cond do
      ref == self -> nil
      MapSet.member?(known, ref) -> ref
      true -> with [one] <- Enum.filter(names, &String.ends_with?(&1, "." <> ref)), do: one
    end
  end
end
