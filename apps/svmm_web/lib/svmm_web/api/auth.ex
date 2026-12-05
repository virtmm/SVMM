defmodule SvmmWeb.API.Auth do
  @moduledoc """
  Plug: authenticates a REST API request by its bearer token (`Authorization: Bearer
  svmm_...`) and assigns `:principal` (see `Svmm.Auth.Policy`). The user is read again on
  every request, so a deleted user or a changed role takes effect at once. No token, or a bad,
  expired or revoked one, is a 401.

  This is the only place that knows tokens are API tokens: a JWT scheme would replace it.
  """
  import Plug.Conn

  alias Svmm.Auth.{Policy, Tokens}

  @behaviour Plug

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         {:ok, record} <- Tokens.authenticate(String.trim(token)),
         %{} = user <- Svmm.Auth.get_user(record.username) do
      assign(conn, :principal, Policy.principal(user, record))
    else
      _ ->
        conn
        |> put_resp_header("www-authenticate", ~s(Bearer realm="svmm"))
        |> SvmmWeb.API.error(401, "unauthorized", "A valid bearer token is required.")
    end
  end
end
