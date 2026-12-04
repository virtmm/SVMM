defmodule SvmmWeb.AuthTest do
  use SvmmWeb.ConnCase, async: false

  alias Svmm.Auth.EKVBackend

  setup do
    name = "login-" <> Base.encode16(:crypto.strong_rand_bytes(4), case: :lower)
    :ok = EKVBackend.put_user(name, "password123")
    on_exit(fn -> EKV.delete(:svmm_cluster, "auth/users/" <> name) end)
    %{name: name}
  end

  for path <- ["/", "/clusters", "/hosts", "/hosts/x", "/vms", "/vms/a/b"] do
    test "GET #{path} redirects to login when anonymous", %{conn: conn} do
      conn = get(conn, unquote(path))
      assert redirected_to(conn) == "/login"
    end
  end

  test "login page renders", %{conn: conn} do
    html = conn |> get(~p"/login") |> html_response(200)
    assert html =~ "Log in"
    assert html =~ ~s(id="login-form")
  end

  test "valid credentials log in and redirect home", %{conn: conn, name: name} do
    conn = post(conn, ~p"/login", %{"user" => %{"username" => name, "password" => "password123"}})
    assert redirected_to(conn) == "/"
    assert get_session(conn, "username") == name

    assert conn |> recycle() |> get(~p"/") |> html_response(200) =~ "Overview"
  end

  test "invalid credentials re-render the form with an error", %{conn: conn, name: name} do
    conn = post(conn, ~p"/login", %{"user" => %{"username" => name, "password" => "wrong"}})
    assert html_response(conn, 200) =~ "Invalid username or password"
    assert get_session(conn, "username") == nil
  end

  test "malformed login params do not crash", %{conn: conn} do
    assert conn |> post(~p"/login", %{}) |> html_response(200) =~ "Invalid username or password"
  end

  test "logout clears the session", %{conn: conn, name: name} do
    conn = conn |> Plug.Test.init_test_session(%{"username" => name}) |> delete(~p"/logout")
    assert redirected_to(conn) == "/login"
    assert get_session(conn, "username") == nil
  end

  test "a logged-in user is redirected away from the login page", %{conn: conn, name: name} do
    conn = conn |> Plug.Test.init_test_session(%{"username" => name}) |> get(~p"/login")
    assert redirected_to(conn) == "/"
  end

  test "a session for a deleted user is rejected", %{conn: conn} do
    conn = conn |> Plug.Test.init_test_session(%{"username" => "ghost"}) |> get(~p"/hosts")
    assert redirected_to(conn) == "/login"
  end
end
