defmodule Svmm.Auth.EKVBackend do
  @moduledoc """
  Local users stored in EKV at `auth/users/<username>` as
  `%{password_hash, roles, created_at}`.

  Passwords are hashed with PBKDF2-HMAC-SHA256 (OTP `:crypto`, no extra
  dependency) and a random salt, stored as
  `pbkdf2-sha256$<iterations>$<salt>$<hash>` (base64). The iteration count comes
  from `config :svmm, :password_iterations` (default 210000).

  `bootstrap/0` creates the `admin` user from `SVMM_ADMIN_PASSWORD` on the
  primary when it does not exist yet.
  """
  @behaviour Svmm.Auth

  require Logger

  @ekv :svmm_cluster
  @prefix "auth/users/"
  @default_iterations 210_000
  @key_length 32

  @impl true
  @spec authenticate(map()) :: {:ok, Svmm.Auth.user()} | {:error, :invalid_credentials}
  def authenticate(%{"username" => username, "password" => password})
      when is_binary(username) and is_binary(password) do
    case EKV.get(@ekv, @prefix <> username) do
      %{password_hash: hash} = user ->
        if verify(password, hash), do: {:ok, public(username, user)}, else: invalid()

      nil ->
        # Same work as a real check, so timing does not reveal which users exist.
        verify(password, dummy_hash())
        invalid()
    end
  end

  def authenticate(_), do: invalid()

  @impl true
  @spec get_user(String.t()) :: Svmm.Auth.user() | nil
  def get_user(username) when is_binary(username) do
    case EKV.get(@ekv, @prefix <> username) do
      nil -> nil
      user -> public(username, user)
    end
  end

  def get_user(_), do: nil

  @doc "Creates or replaces a user."
  @spec put_user(String.t(), String.t(), [String.t()]) :: :ok | {:error, :invalid}
  def put_user(username, password, roles \\ ["admin"])

  def put_user(username, password, roles)
      when is_binary(username) and is_binary(password) and password != "" and username != "" do
    user = %{
      password_hash: hash(password),
      roles: roles,
      created_at: DateTime.utc_now()
    }

    EKV.put(@ekv, @prefix <> username, user)
  end

  def put_user(_username, _password, _roles), do: {:error, :invalid}

  @doc """
  Creates the `admin` user from `SVMM_ADMIN_PASSWORD` if it does not exist.

  Without the variable it fails loudly when `config :svmm, require_admin_password: true`
  (set it in production) and otherwise only logs a warning.
  """
  @spec bootstrap() :: :ok
  def bootstrap do
    cond do
      get_user("admin") ->
        :ok

      password = admin_password() ->
        :ok = put_user("admin", password, ["admin"])
        Logger.info("Created the admin user")

      Application.get_env(:svmm, :require_admin_password, false) ->
        raise "SVMM_ADMIN_PASSWORD must be set to create the admin user"

      true ->
        Logger.warning("No admin user and SVMM_ADMIN_PASSWORD is not set: nobody can log in")
    end

    :ok
  end

  defp admin_password do
    case Application.get_env(:svmm, :admin_password) || System.get_env("SVMM_ADMIN_PASSWORD") do
      pw when is_binary(pw) and pw != "" -> pw
      _ -> nil
    end
  end

  defp public(username, user), do: %{username: username, roles: user.roles}
  defp invalid, do: {:error, :invalid_credentials}

  defp iterations, do: Application.get_env(:svmm, :password_iterations, @default_iterations)

  defp hash(password) do
    salt = :crypto.strong_rand_bytes(16)
    n = iterations()

    ["pbkdf2-sha256", Integer.to_string(n), b64(salt), b64(derive(password, salt, n))]
    |> Enum.join("$")
  end

  defp verify(password, stored) do
    with ["pbkdf2-sha256", n, salt, expected] <- String.split(stored, "$"),
         {n, ""} <- Integer.parse(n),
         {:ok, salt} <- Base.decode64(salt, padding: false),
         {:ok, expected} <- Base.decode64(expected, padding: false) do
      :crypto.hash_equals(derive(password, salt, n), expected)
    else
      _ -> false
    end
  end

  defp derive(password, salt, n), do: :crypto.pbkdf2_hmac(:sha256, password, salt, n, @key_length)
  defp b64(bin), do: Base.encode64(bin, padding: false)

  defp dummy_hash do
    case :persistent_term.get({__MODULE__, :dummy}, nil) do
      nil ->
        h = hash("dummy-password")
        :persistent_term.put({__MODULE__, :dummy}, h)
        h

      h ->
        h
    end
  end
end
