defmodule SvmmWeb.UserAuth do
  @moduledoc """
  Session-based login for the web UI.

  The session cookie (signed by Phoenix) holds the username. Every request and
  every LiveView mount re-reads the user through `Svmm.Auth`, so a deleted user
  loses access immediately. Roles are not enforced yet: any authenticated user
  can do everything.
  """
  import Plug.Conn
  import Phoenix.Controller, only: [redirect: 2, put_flash: 3]

  @session_key "username"

  @doc "Plug: assigns `:current_user` (or nil) from the session."
  @spec fetch_current_user(Plug.Conn.t(), keyword()) :: Plug.Conn.t()
  def fetch_current_user(conn, _opts) do
    assign(conn, :current_user, user_from_session(get_session(conn, @session_key)))
  end

  @doc "Plug: redirects to the login page unless a user is logged in."
  @spec require_authenticated_user(Plug.Conn.t(), keyword()) :: Plug.Conn.t()
  def require_authenticated_user(conn, _opts) do
    if conn.assigns[:current_user] do
      conn
    else
      conn
      |> put_flash(:error, "You must log in to access this page.")
      |> redirect(to: "/login")
      |> halt()
    end
  end

  @doc "Plug: sends an already logged-in user to the home page."
  @spec redirect_if_authenticated(Plug.Conn.t(), keyword()) :: Plug.Conn.t()
  def redirect_if_authenticated(conn, _opts) do
    if conn.assigns[:current_user] do
      conn |> redirect(to: "/") |> halt()
    else
      conn
    end
  end

  @doc "Stores the user in a fresh session."
  @spec log_in_user(Plug.Conn.t(), Svmm.Auth.user()) :: Plug.Conn.t()
  def log_in_user(conn, user) do
    conn
    |> configure_session(renew: true)
    |> clear_session()
    |> put_session(@session_key, user.username)
    |> put_session(:live_socket_id, "users_sessions:#{user.username}")
    |> redirect(to: "/")
  end

  @doc "Drops the session and disconnects the user's LiveViews."
  @spec log_out_user(Plug.Conn.t()) :: Plug.Conn.t()
  def log_out_user(conn) do
    if live_socket_id = get_session(conn, :live_socket_id) do
      SvmmWeb.Endpoint.broadcast(live_socket_id, "disconnect", %{})
    end

    conn
    |> configure_session(renew: true)
    |> clear_session()
    |> redirect(to: "/login")
  end

  @doc "LiveView `on_mount` hook that requires a logged-in user."
  @spec on_mount(:require_authenticated, map(), map(), Phoenix.LiveView.Socket.t()) ::
          {:cont, Phoenix.LiveView.Socket.t()} | {:halt, Phoenix.LiveView.Socket.t()}
  def on_mount(:require_authenticated, _params, session, socket) do
    case user_from_session(session[@session_key]) do
      nil ->
        {:halt,
         socket
         |> Phoenix.LiveView.put_flash(:error, "You must log in.")
         |> Phoenix.LiveView.redirect(to: "/login")}

      user ->
        {:cont, Phoenix.Component.assign(socket, :current_user, user)}
    end
  end

  defp user_from_session(username) when is_binary(username), do: Svmm.Auth.get_user(username)
  defp user_from_session(_), do: nil
end
