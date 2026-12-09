defmodule SvmmWeb.Plugs.ForceHTTPSTest do
  use ExUnit.Case, async: false

  import Plug.Test

  alias SvmmWeb.Plugs.ForceHTTPS

  setup do
    previous = Application.get_env(:svmm_web, :web_tls)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:svmm_web, :web_tls, previous),
        else: Application.delete_env(:svmm_web, :web_tls)
    end)
  end

  defp mode(settings), do: Application.put_env(:svmm_web, :web_tls, settings)
  defp run(conn), do: ForceHTTPS.call(conn, ForceHTTPS.init([]))

  test "off: nothing is redirected and no HSTS is sent" do
    mode(mode: :off)
    conn = run(conn(:get, "http://lab.local/vms"))
    refute conn.halted
    assert Plug.Conn.get_resp_header(conn, "strict-transport-security") == []
  end

  test "without any setting the server is plain HTTP (development and tests)" do
    Application.delete_env(:svmm_web, :web_tls)
    refute run(conn(:get, "http://lab.local/")).halted
  end

  describe "on" do
    setup do: mode(mode: :on, https_port: 4443)

    test "a plain GET goes to the same name on the HTTPS port, with path and query" do
      conn = run(conn(:get, "http://lab.local:4000/vms?q=a%20b"))
      assert conn.halted and conn.status == 301
      assert Plug.Conn.get_resp_header(conn, "location") == ["https://lab.local:4443/vms?q=a%20b"]
    end

    test "port 443 is left out of the address" do
      mode(mode: :on, https_port: 443)
      conn = run(conn(:get, "http://lab.local/"))
      assert Plug.Conn.get_resp_header(conn, "location") == ["https://lab.local/"]
    end

    test "a POST keeps its method with a 307" do
      conn = run(conn(:post, "http://lab.local:4000/api/v1/vms", "{}"))
      assert conn.status == 307
    end

    test "an IPv6 literal is bracketed" do
      conn = run(%{conn(:get, "http://lab.local/") | host: "fd00::1"})
      assert Plug.Conn.get_resp_header(conn, "location") == ["https://[fd00::1]:4443/"]
    end

    test "HTTPS passes and says it must be used" do
      conn = run(conn(:get, "https://lab.local:4443/"))
      refute conn.halted

      assert [hsts] = Plug.Conn.get_resp_header(conn, "strict-transport-security")
      assert hsts =~ "max-age="
    end

    test "localhost is not redirected, so a local check and a tunnel work" do
      for host <- ["localhost", "127.0.0.1"] do
        refute run(%{conn(:get, "http://x/") | host: host}).halted
      end
    end

    test "a forwarded-proto header does not turn a plain request into HTTPS" do
      conn =
        conn(:get, "http://lab.local:4000/")
        |> Plug.Conn.put_req_header("x-forwarded-proto", "https")
        |> run()

      assert conn.halted
    end
  end

  describe "proxy" do
    setup do: mode(mode: :proxy, https_port: 4443)

    test "plain requests are redirected to the same host without a port" do
      conn = run(conn(:get, "http://lab.local:4000/vms"))
      assert conn.status == 301
      assert Plug.Conn.get_resp_header(conn, "location") == ["https://lab.local/vms"]
    end

    test "what the proxy says is HTTPS is accepted" do
      conn =
        conn(:get, "http://lab.local:4000/")
        |> Plug.Conn.put_req_header("x-forwarded-proto", "https")
        |> run()

      refute conn.halted
    end
  end
end
