defmodule Svmm.Audit do
  @moduledoc """
  The audit trail: who did what, through which door. The REST API records every request that
  changes something and every refused request (no or bad token, role too low, cluster not
  allowed). Entries live in EKV (`audit/<time>-<n>`), so they replicate with the rest, and
  are dropped after `config :svmm, :audit_retention_days` (default 180).

  An entry: `at`, `actor` (username, or `nil` when nobody was identified), `via` (`:token`,
  `:session` or `:none`), `token_id`, `action` (for example `"vm.delete"`), `target`,
  `outcome` (`:ok`, `:error` or `:denied`), `status` (HTTP), `remote_ip` and `detail` (a map
  of safe values: never secrets, never whole XML documents).
  """

  @ekv :svmm_cluster
  @prefix "audit/"
  @default_retention_days 180

  @type entry :: %{
          at: DateTime.t(),
          actor: String.t() | nil,
          via: :token | :session | :none,
          token_id: String.t() | nil,
          action: String.t(),
          target: String.t() | nil,
          outcome: :ok | :error | :denied,
          status: non_neg_integer() | nil,
          remote_ip: String.t() | nil,
          detail: map()
        }

  @doc "Records an entry (missing fields get defaults)."
  @spec record(map()) :: :ok
  def record(attrs) do
    now = Map.get(attrs, :at, DateTime.utc_now())

    entry =
      Map.merge(
        %{
          at: now,
          actor: nil,
          via: :none,
          token_id: nil,
          action: "unknown",
          target: nil,
          outcome: :ok,
          status: nil,
          remote_ip: nil,
          detail: %{}
        },
        Map.put(attrs, :at, now)
      )

    key =
      "#{@prefix}#{pad(DateTime.to_unix(now, :microsecond))}-#{System.unique_integer([:positive])}"

    :ok = EKV.put(@ekv, key, entry)
    if :rand.uniform(200) == 1, do: prune(now)
    :ok
  end

  @doc """
  Entries, newest first. Options: `:limit` (default 100), `:actor`, `:action` (a prefix such as
  `"vm."`) and `:outcome`.
  """
  @spec list(keyword()) :: [entry()]
  def list(opts \\ []) do
    @ekv
    |> EKV.scan(@prefix)
    |> Enum.sort_by(&elem(&1, 0), :desc)
    |> Stream.map(&elem(&1, 1))
    |> Stream.filter(&field_is?(&1, :actor, opts[:actor]))
    |> Stream.filter(&field_is?(&1, :outcome, opts[:outcome]))
    |> Stream.filter(&prefixed?(&1, opts[:action]))
    |> Enum.take(Keyword.get(opts, :limit, 100))
  end

  @doc "Deletes the entries older than the retention period."
  @spec prune(DateTime.t()) :: :ok
  def prune(now \\ DateTime.utc_now()) do
    days = Application.get_env(:svmm, :audit_retention_days, @default_retention_days)
    limit = "#{@prefix}#{pad(DateTime.to_unix(DateTime.add(now, -days * 86_400), :microsecond))}"

    for {key, _entry, _vsn} <- EKV.scan(@ekv, @prefix), key < limit, do: EKV.delete(@ekv, key)
    :ok
  end

  defp field_is?(_entry, _field, nil), do: true
  defp field_is?(entry, field, wanted), do: Map.get(entry, field) == wanted

  defp prefixed?(_entry, nil), do: true
  defp prefixed?(entry, prefix), do: String.starts_with?(entry.action, prefix)

  defp pad(n), do: n |> Integer.to_string() |> String.pad_leading(20, "0")
end
