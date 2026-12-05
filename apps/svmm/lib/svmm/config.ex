defmodule Svmm.Config do
  @moduledoc """
  Reads configuration from a dotenv-style svmm.conf file.
  The configuration file allows for you to provide configuration in different ways, for different use cases.

  Searches in order: `./svmm.conf`, `/etc/svmm.conf`.
  Environment varilables take precedence over the config file, and application environment takes precedence over both.

  Falls back to environment variables if no file is found.

  The same file can be used as a systemd EnvironmentFile.
  """
  require Logger

  @default_shards 2
  @default_cluster_size 1
  @default_grpc_port 50_051

  @keys [
    {"NODE_NAME", :node_name},
    {"ERLANG_COOKIE", :erlang_cookie},
    {"NODE_ROLE", :node_role},
    {"EKV_DATA_DIR", :ekv_data_dir},
    {"DNS_CLUSTER_QUERY", :dns_cluster_query},
    {"CLUSTER_SIZE", :cluster_size},
    {"EKV_SHARDS", :ekv_shards},
    {"GRPC_PORT", :grpc_port},
    {"GRPC_ENABLED", :grpc_enabled},
    # TLS of the agent channel (mTLS): on unless GRPC_TLS=false (development only). See Svmm.Grpc.TLS.
    {"GRPC_TLS", :grpc_tls},
    {"GRPC_TLS_CERT", :grpc_tls_cert},
    {"GRPC_TLS_KEY", :grpc_tls_key},
    {"GRPC_TLS_CA", :grpc_tls_ca},
    # Operator decision when a multi-member primary finds stale EKV data at
    # startup: "trust" or "wipe". Set for one start only. See Svmm.StaleStartup.
    {"EKV_STALE_STARTUP", :ekv_stale_startup}
  ]

  @spec load() :: %{String.t() => String.t()}
  def load do
    file_config =
      case find_config_file() do
        {:ok, path} ->
          parse_file(path)

        :none ->
          Logger.debug(
            "No svmm.conf found at #{inspect(config_paths())}, using environment variables"
          )

          %{}
      end

    # Precedence (highest first), matching the moduledoc: application
    # environment, then OS environment variables, then the config file.
    Map.new(@keys, fn {env_key, app_key} ->
      value =
        app_env_as_string(app_key) ||
          System.get_env(env_key) ||
          Map.get(file_config, env_key)

      {env_key, value}
    end)
  end

  defp app_env_as_string(key) do
    case Application.get_env(:svmm, key) do
      nil -> nil
      val when is_binary(val) -> val
      val when is_atom(val) -> Atom.to_string(val)
      val -> to_string(val)
    end
  end

  @spec node_role(%{String.t() => String.t() | nil}) :: :primary | :replica
  def node_role(config) do
    case config["NODE_ROLE"] do
      role when is_binary(role) ->
        if String.downcase(String.trim(role)) == "replica", do: :replica, else: :primary

      _ ->
        :primary
    end
  end

  @spec node_name(%{String.t() => String.t() | nil}) :: atom() | nil
  def node_name(config) do
    case config["NODE_NAME"] do
      nil -> nil
      "" -> nil
      name -> String.to_atom(name)
    end
  end

  @spec cookie(%{String.t() => String.t() | nil}) :: atom() | nil
  def cookie(config) do
    case config["ERLANG_COOKIE"] do
      nil -> nil
      "" -> nil
      cookie -> String.to_atom(cookie)
    end
  end

  @spec primary_address(%{String.t() => String.t() | nil}) :: String.t() | nil
  def primary_address(config), do: config["DNS_CLUSTER_QUERY"]

  @spec ekv_data_dir(%{String.t() => String.t() | nil}) :: String.t()
  def ekv_data_dir(config) do
    config["EKV_DATA_DIR"] || Path.expand("data/ekv_store")
  end

  @spec cluster_size(%{String.t() => String.t() | nil}) :: integer()
  def cluster_size(config) do
    with value when is_binary(value) <- config["CLUSTER_SIZE"],
         {int_value, ""} <- Integer.parse(value) do
      int_value
    else
      value when is_integer(value) -> value
      _ -> @default_cluster_size
    end
  end

  @spec ekv_shards(%{String.t() => String.t() | nil}) :: integer()
  def ekv_shards(config) do
    with value when is_binary(value) <- config["EKV_SHARDS"],
         {int_value, ""} <- Integer.parse(value) do
      int_value
    else
      value when is_integer(value) -> value
      _ -> @default_shards
    end
  end

  @spec grpc_port(%{String.t() => String.t() | nil}) :: integer()
  def grpc_port(config) do
    with value when is_binary(value) <- config["GRPC_PORT"],
         {int_value, ""} <- Integer.parse(value) do
      int_value
    else
      value when is_integer(value) -> value
      _ -> @default_grpc_port
    end
  end

  @spec grpc_enabled?(%{String.t() => String.t() | nil}) :: boolean()
  def grpc_enabled?(config) do
    case config["GRPC_ENABLED"] do
      nil ->
        true

      val when is_boolean(val) ->
        val

      val when is_binary(val) ->
        String.downcase(String.trim(val)) not in ["false", "0", "no"]

      _ ->
        true
    end
  end

  @default_pki_dir "/etc/svmm/pki"

  @doc """
  Whether the agent channel uses mutual TLS. On unless `GRPC_TLS` is `false`, `0` or `no`;
  without the setting, `config :svmm, :grpc_tls_default` decides (true; the dev and test
  environments turn it off).
  """
  @spec grpc_tls?(%{String.t() => String.t() | nil}) :: boolean()
  def grpc_tls?(config) do
    case config["GRPC_TLS"] do
      nil -> Application.get_env(:svmm, :grpc_tls_default, true)
      val when is_boolean(val) -> val
      val when is_binary(val) -> String.downcase(String.trim(val)) not in ["false", "0", "no"]
      _ -> true
    end
  end

  @doc "The server certificate, its key and the CA that signs agent certificates."
  @spec grpc_tls_files(%{String.t() => String.t() | nil}) :: %{
          cert: String.t(),
          key: String.t(),
          ca: String.t()
        }
  def grpc_tls_files(config) do
    %{
      cert: config["GRPC_TLS_CERT"] || Path.join(@default_pki_dir, "server.crt"),
      key: config["GRPC_TLS_KEY"] || Path.join(@default_pki_dir, "server.key"),
      ca: config["GRPC_TLS_CA"] || Path.join(@default_pki_dir, "ca.crt")
    }
  end

  @doc false
  defp config_paths do
    [Path.expand("svmm.conf"), "/etc/svmm.conf"]
  end

  @doc """
  The configuration file in use, or `:none` when only environment variables and
  defaults apply. `load/0` is called from several places, so it stays silent;
  `Svmm.Startup` reports this once at boot.
  """
  @spec config_source() :: {:ok, String.t()} | :none
  def config_source, do: find_config_file()

  @doc "The locations searched for `svmm.conf`, in order."
  @spec search_paths() :: [String.t()]
  def search_paths, do: config_paths()

  defp find_config_file do
    Enum.find_value(config_paths(), :none, fn path ->
      if File.exists?(path), do: {:ok, path}
    end)
  end

  @doc false
  @spec parse_file(String.t()) :: %{String.t() => String.t()}
  def parse_file(path) do
    path
    |> File.read!()
    |> parse_string()
  end

  @doc false
  @spec parse_string(String.t()) :: %{String.t() => String.t()}
  def parse_string(content) do
    content
    |> String.split("\n")
    |> Enum.reduce(%{}, fn line, acc ->
      line = String.trim(line)

      case line do
        "" -> acc
        "#" <> _ -> acc
        _ -> parse_line(line, acc)
      end
    end)
  end

  @doc false
  defp parse_line(line, acc) do
    case String.split(line, "=", parts: 2) do
      [key, value] ->
        Map.put(acc, String.trim(key), String.trim(value))

      _ ->
        acc
    end
  end
end
