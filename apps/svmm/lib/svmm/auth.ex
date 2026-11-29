defmodule Svmm.Auth do
  @moduledoc """
  User authentication, with a swappable backend (see `docs/Authentication.md`).

  The default backend is `Svmm.Auth.EKVBackend` (local users stored in EKV, so
  they replicate to replicas). Configure another with
  `config :svmm, :auth_backend, MyBackend`.

  Roles (`admin`, `operator`, `viewer`) are stored with the user but are not
  enforced yet: any authenticated user can do everything.
  """

  @type user :: %{username: String.t(), roles: [String.t()]}

  @callback authenticate(credentials :: map()) :: {:ok, user()} | {:error, :invalid_credentials}
  @callback get_user(username :: String.t()) :: user() | nil

  @spec authenticate(map()) :: {:ok, user()} | {:error, :invalid_credentials}
  def authenticate(credentials), do: backend().authenticate(credentials)

  @spec get_user(String.t()) :: user() | nil
  def get_user(username), do: backend().get_user(username)

  defp backend, do: Application.get_env(:svmm, :auth_backend, Svmm.Auth.EKVBackend)
end
