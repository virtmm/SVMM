defmodule Svmm.ConfigTest do
  use ExUnit.Case, async: true

  alias Svmm.Config

  describe "parse_string/1" do
    test "parses key=value pairs" do
      content = """
      NODE_NAME=svmm_master@10.0.0.100
      NODE_ROLE=primary
      EKV_DATA_DIR=/var/lib/ekv
      """

      assert %{
               "NODE_NAME" => "svmm_master@10.0.0.100",
               "NODE_ROLE" => "primary",
               "EKV_DATA_DIR" => "/var/lib/ekv"
             } = Config.parse_string(content)
    end

    test "skips blank lines and comments" do
      content = """
      # This is a comment
      NODE_ROLE=replica

      # Another comment
      DNS_CLUSTER_QUERY=10.0.0.100
      """

      result = Config.parse_string(content)
      assert result["NODE_ROLE"] == "replica"
      assert result["DNS_CLUSTER_QUERY"] == "10.0.0.100"
      assert map_size(result) == 2
    end

    test "splits on first = only, preserving values with =" do
      content = "ERLANG_COOKIE=secret=with=equals"
      assert %{"ERLANG_COOKIE" => "secret=with=equals"} = Config.parse_string(content)
    end

    test "trims whitespace from keys and values" do
      content = "  NODE_ROLE  =  replica  "
      assert %{"NODE_ROLE" => "replica"} = Config.parse_string(content)
    end
  end

  describe "node_role/1" do
    test "returns :primary by default" do
      assert :primary == Config.node_role(%{"NODE_ROLE" => nil})
      assert :primary == Config.node_role(%{"NODE_ROLE" => "primary"})
      assert :primary == Config.node_role(%{"NODE_ROLE" => "anything"})
    end

    test "returns :replica when configured" do
      assert :replica == Config.node_role(%{"NODE_ROLE" => "replica"})
    end
  end

  describe "node_name/1" do
    test "returns atom from string" do
      assert :"counter@10.0.0.1" == Config.node_name(%{"NODE_NAME" => "counter@10.0.0.1"})
    end

    test "returns nil when not set" do
      assert nil == Config.node_name(%{"NODE_NAME" => nil})
      assert nil == Config.node_name(%{"NODE_NAME" => ""})
    end
  end

  describe "default_node_name/1" do
    setup do
      Application.put_env(:svmm, :default_node_name, true)
      on_exit(fn -> Application.put_env(:svmm, :default_node_name, false) end)
    end

    test "a primary is primary@<DNS_CLUSTER_QUERY>, or loopback without it" do
      assert :"primary@10.0.0.1" == Config.default_node_name(%{"DNS_CLUSTER_QUERY" => "10.0.0.1"})
      assert :"primary@127.0.0.1" == Config.default_node_name(%{})
    end

    test "a replica is replica@<an IPv4 address>" do
      name =
        Config.default_node_name(%{"NODE_ROLE" => "replica", "DNS_CLUSTER_QUERY" => "10.0.0.1"})

      assert to_string(name) =~ ~r/^replica@\d+\.\d+\.\d+\.\d+$/
    end

    test "is off when disabled" do
      Application.put_env(:svmm, :default_node_name, false)
      assert nil == Config.default_node_name(%{})
    end
  end

  describe "problems/1" do
    @good %{
      "SERVER_IP" => "10.0.0.1",
      "NODE_NAME" => "primary@10.0.0.1",
      "ERLANG_COOKIE" => "a-long-enough-secret",
      "EKV_DATA_DIR" => "/var/lib/svmm/ekv"
    }

    test "nothing wrong with complete settings" do
      assert [] == Config.problems(@good)
    end

    test "everything missing is reported" do
      assert length(Config.problems(%{"NODE_ROLE" => "primary"})) >= 3
    end

    test "SERVER_IP is an alias of DNS_CLUSTER_QUERY" do
      assert "10.0.0.1" == Config.primary_address(%{"SERVER_IP" => "10.0.0.1"})

      assert "10.0.0.2" ==
               Config.primary_address(%{
                 "DNS_CLUSTER_QUERY" => "10.0.0.2",
                 "SERVER_IP" => "10.0.0.1"
               })
    end

    test "a short name, a wrong primary name and a short cookie are refused" do
      assert Enum.any?(
               Config.problems(Map.put(@good, "NODE_NAME", "primary@host")),
               &(&1 =~ "NODE_NAME must be")
             )

      assert [msg] = Config.problems(Map.put(@good, "NODE_NAME", "primary@10.0.0.9"))
      assert msg =~ "must be primary@10.0.0.1"
      assert [msg] = Config.problems(Map.put(@good, "ERLANG_COOKIE", "short"))
      assert msg =~ "ERLANG_COOKIE"
    end

    test "a replica may have any valid name" do
      config = Map.merge(@good, %{"NODE_ROLE" => "replica", "NODE_NAME" => "replica@10.0.0.2"})
      assert [] == Config.problems(config)
    end
  end

  describe "cookie/1" do
    test "returns atom from string" do
      assert :my_secret == Config.cookie(%{"ERLANG_COOKIE" => "my_secret"})
    end

    test "returns nil when not set" do
      assert nil == Config.cookie(%{"ERLANG_COOKIE" => nil})
    end
  end

  describe "ekv_data_dir/1" do
    test "returns configured value" do
      assert "/custom/path" == Config.ekv_data_dir(%{"EKV_DATA_DIR" => "/custom/path"})
    end

    test "returns default when not set" do
      path = Config.ekv_data_dir(%{"EKV_DATA_DIR" => nil})

      assert Path.type(path) == :absolute
      assert Path.relative_to_cwd(path) == "data/ekv_store"
    end
  end
end
