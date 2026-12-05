defmodule Svmm.Auth.Tokens do
  @moduledoc """
  Personal API tokens, sent as `Authorization: Bearer <token>`.

  A token belongs to a user and has a role (`viewer`, `power_user` or `admin`) that can only
  lower what the user may do, never raise it (see `Svmm.Auth.Policy.principal/2`). The user
  is looked up on every request, so deleting the user or changing their roles or clusters
  takes effect on their tokens at once.

  A token looks like `svmm_<id>_<secret>`: a 16 character hex id and a random secret. Only the
  SHA-256 of the secret is stored (EKV, `auth/tokens/<id>`); the secret is high entropy, so a
  fast hash is enough. The token is shown once, when it is created. This is the scheme to
  replace with JWT later: callers only use `authenticate/2`.
  """

  @ekv :svmm_cluster
  @prefix "auth/tokens/"
  @touch_after_s 60
  @roles ["viewer", "power_user", "admin"]

  @type t :: %{
          id: String.t(),
          username: String.t(),
          name: String.t(),
          role: String.t(),
          hash: String.t(),
          created_at: DateTime.t(),
          expires_at: DateTime.t() | nil,
          last_used_at: DateTime.t() | nil
        }

  @doc """
  Creates a token for `username`. Attributes: `name` (required), `role` (default `viewer`) and
  `expires_in_days` (default 90, `nil` for none). Returns the secret token string, which is
  never stored, and the stored record.
  """
  @spec create(String.t(), map(), DateTime.t()) ::
          {:ok, String.t(), t()} | {:error, :invalid}
  def create(username, attrs, now \\ DateTime.utc_now()) when is_binary(username) do
    name = attrs |> Map.get(:name, "") |> to_string() |> String.trim()
    role = Map.get(attrs, :role, "viewer")
    days = Map.get(attrs, :expires_in_days, 90)

    if name != "" and role in @roles and (is_nil(days) or (is_integer(days) and days > 0)) do
      id = Base.encode16(:crypto.strong_rand_bytes(8), case: :lower)
      secret = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

      record = %{
        id: id,
        username: username,
        name: name,
        role: role,
        hash: digest(secret),
        created_at: now,
        expires_at: days && DateTime.add(now, days * 86_400),
        last_used_at: nil
      }

      :ok = EKV.put(@ekv, @prefix <> id, record)
      {:ok, "svmm_#{id}_#{secret}", record}
    else
      {:error, :invalid}
    end
  end

  @doc "Checks a bearer token and returns its record."
  @spec authenticate(String.t(), DateTime.t()) ::
          {:ok, t()} | {:error, :invalid_token | :expired}
  def authenticate(token, now \\ DateTime.utc_now())

  def authenticate("svmm_" <> <<id::binary-size(16), "_", secret::binary>>, now) do
    case EKV.get(@ekv, @prefix <> id) do
      %{hash: hash} = record ->
        cond do
          not :crypto.hash_equals(digest(secret), hash) -> {:error, :invalid_token}
          expired?(record, now) -> {:error, :expired}
          true -> {:ok, touch(record, now)}
        end

      nil ->
        # Same work as a real check.
        :crypto.hash_equals(digest(secret), digest("unknown"))
        {:error, :invalid_token}
    end
  end

  def authenticate(_token, _now), do: {:error, :invalid_token}

  @doc "The tokens of one user, or every token with `:all`, newest first."
  @spec list(String.t() | :all) :: [t()]
  def list(owner) do
    @ekv
    |> EKV.scan(@prefix)
    |> Enum.map(&elem(&1, 1))
    |> Enum.filter(&(owner == :all or &1.username == owner))
    |> Enum.sort_by(& &1.created_at, {:desc, DateTime})
  end

  @spec get(String.t()) :: t() | nil
  def get(id) when is_binary(id), do: EKV.get(@ekv, @prefix <> id)

  @doc "Revokes a token; revoking an unknown one is not an error."
  @spec revoke(String.t()) :: :ok
  def revoke(id) when is_binary(id), do: EKV.delete(@ekv, @prefix <> id)

  @doc "Revokes every token of a user."
  @spec revoke_all(String.t()) :: :ok
  def revoke_all(username) do
    for token <- list(username), do: revoke(token.id)
    :ok
  end

  @doc "The roles a token can have."
  @spec roles() :: [String.t()]
  def roles, do: @roles

  defp expired?(%{expires_at: nil}, _now), do: false
  defp expired?(%{expires_at: at}, now), do: DateTime.compare(now, at) != :lt

  # Remembering the last use costs a replicated write, so not on every request.
  defp touch(%{last_used_at: last} = record, now) do
    if is_nil(last) or DateTime.diff(now, last) >= @touch_after_s do
      updated = %{record | last_used_at: now}
      EKV.put(@ekv, @prefix <> record.id, updated)
      updated
    else
      record
    end
  end

  defp digest(secret), do: :crypto.hash(:sha256, secret) |> Base.encode16(case: :lower)
end
