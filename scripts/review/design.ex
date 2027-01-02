defmodule Svmm.Review.Design do
  @moduledoc """
  The *design context* of a repository (see `docs/12-design-context.md`): functional modules,
  decisions and constraints from `.review/design.json`, and one change note per pull request from
  `.review/changes/<PR>.json`.

  This module validates them and checks their cross references, against each other and against the
  components of `boundaries.json`. It is pure: `check/3` takes decoded data, `check_dir/1` reads a
  local `.review` directory (used by `mix review.design`).
  """

  @module_status ~w(active planned deprecated)
  @decision_status ~w(proposed accepted superseded rejected)
  @constraint_kind ~w(assumption invariant contract limitation)

  @type problem :: %{level: :error | :warning, message: String.t()}

  @doc """
  Problems in `design` and its `changes`. `component_ids` is the list of component ids of
  `boundaries.json`, or `nil` to skip the component check.
  """
  @spec check(map(), [map()], [String.t()] | nil) :: [problem()]
  def check(design, changes, component_ids) do
    modules = list(design, "modules")
    decisions = list(design, "decisions")
    constraints = list(design, "constraints")

    module_ids = ids(modules)
    decision_ids = ids(decisions)
    constraint_ids = ids(constraints)

    List.flatten([
      top_level(design),
      Enum.map(modules, &check_module(&1, component_ids)),
      Enum.map(decisions, &check_decision(&1, module_ids, decision_ids)),
      superseded_status(decisions),
      Enum.map(constraints, &check_constraint(&1, module_ids)),
      duplicates("module", modules),
      duplicates("decision", decisions),
      duplicates("constraint", constraints),
      Enum.map(changes, &check_change(&1, module_ids, decision_ids, constraint_ids))
    ])
    |> Enum.map(&error/1)
  end

  @doc "Components of `boundaries.json` a module claims (ids, or `prefix.*`)."
  @spec module_components(map(), [String.t()]) :: [String.t()]
  def module_components(module, component_ids) do
    patterns = List.wrap(module["components"])
    Enum.filter(component_ids, fn id -> Enum.any?(patterns, &matches?(&1, id)) end)
  end

  @doc "Reads `design.json`, `changes/*.json` and `boundaries.json` from a `.review` directory."
  @spec check_dir(Path.t()) :: {:ok, [problem()]} | {:error, :no_design}
  def check_dir(dir) do
    design_path = Path.join(dir, "design.json")

    if File.exists?(design_path) do
      with {:ok, design} <- read_json(design_path) do
        {changes, read_problems} = read_changes(dir)
        components = read_components(dir)
        {:ok, read_problems ++ check(design, changes, components)}
      else
        {:error, problem} -> {:ok, [problem]}
      end
    else
      {:error, :no_design}
    end
  end

  # ── checks ────────────────────────────────────────────────────────────────

  defp top_level(design) do
    for key <- ~w(version repository), blank?(design[key]), do: "design.json: missing #{key}"
  end

  defp check_module(m, component_ids) do
    missing = required(m, "module #{m["id"]}", ~w(id name summary why status))

    status =
      if m["status"] in @module_status or blank?(m["status"]),
        do: [],
        else: ["module #{m["id"]}: status must be one of #{Enum.join(@module_status, ", ")}"]

    stale =
      if is_list(component_ids) do
        for pattern <- List.wrap(m["components"]),
            not Enum.any?(component_ids, &matches?(pattern, &1)),
            do: "module #{m["id"]}: component #{pattern} is not in boundaries.json"
      else
        []
      end

    missing ++ status ++ stale
  end

  defp check_decision(d, module_ids, decision_ids) do
    name = "decision #{d["id"]}"
    missing = required(d, name, ~w(id title status date context decision))

    status =
      if d["status"] in @decision_status or blank?(d["status"]),
        do: [],
        else: ["#{name}: status must be one of #{Enum.join(@decision_status, ", ")}"]

    missing ++
      status ++
      dangling(name, "module", d["modules"], module_ids) ++
      dangling(name, "decision", d["supersedes"], decision_ids)
  end

  defp check_constraint(c, module_ids) do
    name = "constraint #{c["id"]}"
    missing = required(c, name, ~w(id kind statement))

    kind =
      if c["kind"] in @constraint_kind or blank?(c["kind"]),
        do: [],
        else: ["#{name}: kind must be one of #{Enum.join(@constraint_kind, ", ")}"]

    between =
      if List.wrap(c["between"]) == [],
        do: ["#{name}: between needs at least one module"],
        else: []

    missing ++ kind ++ between ++ dangling(name, "module", c["between"], module_ids)
  end

  defp check_change(ch, module_ids, decision_ids, constraint_ids) do
    name = "change #{inspect(ch["pr"] || ch["title"])}"

    required(ch, name, ~w(pr summary why)) ++
      dangling(name, "module", ch["modules"], module_ids) ++
      dangling(name, "decision", ch["decisions"], decision_ids) ++
      dangling(name, "constraint", ch["constraints"], constraint_ids)
  end

  defp superseded_status(decisions) do
    by_id = Map.new(decisions, &{&1["id"], &1})

    for d <- decisions,
        old_id <- List.wrap(d["supersedes"]),
        old = by_id[old_id],
        old["status"] != "superseded",
        do:
          "decision #{old_id} is superseded by #{d["id"]} but its status is #{old["status"]}; set it to superseded"
  end

  defp duplicates(kind, items) do
    for {id, n} <- Enum.frequencies(ids(items)), n > 1, do: "duplicate #{kind} id #{id}"
  end

  # ── helpers ───────────────────────────────────────────────────────────────

  defp dangling(name, kind, refs, known) do
    for ref <- List.wrap(refs), ref not in known, do: "#{name}: unknown #{kind} #{ref}"
  end

  defp required(map, name, keys),
    do: for(key <- keys, blank?(map[key]), do: "#{name}: missing #{key}")

  defp blank?(v), do: v in [nil, "", []]

  defp list(design, key) do
    case design[key] do
      l when is_list(l) -> Enum.filter(l, &is_map/1)
      _ -> []
    end
  end

  defp ids(items), do: for(i <- items, is_binary(i["id"]), do: i["id"])

  defp matches?(pattern, id) do
    if String.ends_with?(pattern, ".*"),
      do: String.starts_with?(id, String.trim_trailing(pattern, "*")),
      else: pattern == id or String.starts_with?(id, pattern <> ".")
  end

  defp error(message), do: %{level: :error, message: message}

  # ── files ─────────────────────────────────────────────────────────────────

  defp read_json(path) do
    with {:ok, raw} <- File.read(path),
         {:ok, decoded} when is_map(decoded) <- Jason.decode(raw) do
      {:ok, decoded}
    else
      _ -> {:error, error("#{Path.basename(path)} is not readable JSON")}
    end
  end

  defp read_changes(dir) do
    results =
      dir
      |> Path.join("changes/*.json")
      |> Path.wildcard()
      |> Enum.sort()
      |> Enum.map(&read_json/1)

    {for({:ok, c} <- results, do: c), for({:error, p} <- results, do: p)}
  end

  defp read_components(dir) do
    with {:ok, boundaries} <- read_json(Path.join(dir, "boundaries.json")) do
      for c <- List.wrap(boundaries["components"]), is_binary(c["id"]), do: c["id"]
    else
      _ -> nil
    end
  end
end
