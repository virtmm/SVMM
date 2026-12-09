defmodule SvmmWeb.Plugs.ForceHTTPS do
  @moduledoc """
  Sends plain HTTP to HTTPS, as the operator configured at start (`WEB_TLS`, see
  `config/runtime.exs`). Runtime configuration, so one release serves all three setups:

    * `:on` (default in production): the server has its own HTTPS listener (`HTTPS_PORT`). A
      request on the plain port is answered with a redirect to the same host name on the HTTPS
      port, and HTTPS answers carry `Strict-Transport-Security`.
    * `:proxy`: the server only speaks HTTP behind a proxy that ends TLS and sets
      `X-Forwarded-Proto`; plain requests are redirected to the same host without a port.
    * `:off`: nothing is redirected. Development, tests, and a deliberate setup without TLS.

  `localhost` and `127.0.0.1` are never redirected, so a health check or a local `curl` on
  the server machine works in every mode.

  The setting is `config :svmm_web, :web_tls, mode: :on | :proxy | :off, https_port: 443`.
  """

  @behaviour Plug

  import Plug.Conn

  @exclude [hosts: ["localhost", "127.0.0.1"]]
  @hsts "max-age=31536000"

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    settings = Application.get_env(:svmm_web, :web_tls, [])

    case Keyword.get(settings, :mode, :off) do
      :off ->
        conn

      :proxy ->
        Plug.SSL.call(conn, Plug.SSL.init(rewrite_on: [:x_forwarded_proto], exclude: @exclude))

      :on ->
        native(conn, Keyword.get(settings, :https_port, 443))
    end
  end

  defp native(%Plug.Conn{scheme: :https} = conn, _port),
    do: put_resp_header(conn, "strict-transport-security", @hsts)

  defp native(%Plug.Conn{host: host} = conn, port) do
    if host in @exclude[:hosts], do: conn, else: redirect(conn, port)
  end

  # A GET or HEAD is moved for good; anything else keeps its method and body with a 307.
  defp redirect(conn, port) do
    status = if conn.method in ["GET", "HEAD"], do: 301, else: 307
    query = if conn.query_string == "", do: "", else: "?" <> conn.query_string
    host = if String.contains?(conn.host, ":"), do: "[" <> conn.host <> "]", else: conn.host
    authority = if port == 443, do: host, else: "#{host}:#{port}"

    conn
    |> put_resp_header("location", "https://#{authority}#{conn.request_path}#{query}")
    |> send_resp(status, "")
    |> halt()
  end
end
