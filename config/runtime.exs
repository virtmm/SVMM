import Config

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# Settings come from the OS environment first, then from svmm.conf (searched in
# ./svmm.conf, then /etc/svmm.conf, the same order and format as Svmm.Config).
# Anything set in neither place keeps the default of the current environment:
# dev and test need no secret or host, prod requires SECRET_KEY_BASE.
# The file is not read in the test environment, so tests do not depend on the
# machine they run on.
file_config =
  with true <- config_env() != :test,
       path when is_binary(path) <-
         Enum.find([Path.expand("svmm.conf"), "/etc/svmm.conf"], &File.exists?/1) do
    path
    |> File.read!()
    |> String.split("\n")
    |> Enum.reduce(%{}, fn line, acc ->
      case String.split(String.trim(line), "=", parts: 2) do
        ["#" <> _, _] -> acc
        [key, value] when key != "" -> Map.put(acc, String.trim(key), String.trim(value))
        _ -> acc
      end
    end)
  else
    _ -> %{}
  end

setting = fn key, default ->
  case System.get_env(key) || Map.get(file_config, key) do
    nil -> default
    "" -> default
    value -> value
  end
end

# Address the web UI listens on, for dev and prod alike.
#
#   LISTEN_IP unset   dev: 127.0.0.1 (this machine only), prod: all interfaces
#   LISTEN_IP=0.0.0.0 all IPv4 interfaces
#   LISTEN_IP=::      all interfaces, IPv4 and IPv6
#   LISTEN_IP=10.1.2.3 only that interface (use the server's external IP)
#
# runtime.exs runs after dev.exs, so this overrides the `ip:` set there.
default_listen_ip = if config_env() == :prod, do: "::", else: "127.0.0.1"
listen_ip_value = setting.("LISTEN_IP", default_listen_ip)

listen_ip =
  case :inet.parse_address(String.to_charlist(listen_ip_value)) do
    {:ok, ip} -> ip
    {:error, _} -> raise "LISTEN_IP is not a valid IP address: #{inspect(listen_ip_value)}"
  end

config :svmm_web, SvmmWeb.Endpoint,
  http: [ip: listen_ip, port: String.to_integer(setting.("PORT", "4000"))]

if config_env() == :prod do
  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    setting.("SECRET_KEY_BASE", nil) ||
      raise """
      SECRET_KEY_BASE is missing (set it in the environment or in svmm.conf).
      You can generate one by calling: mix phx.gen.secret
      """

  # Make it possiblle to configure the cluster and the host in an HA environment, using DNS records.
  host =
    setting.("PHX_HOST", nil) || setting.("DNS_CLUSTER_QUERY", nil) || setting.("SERVER_IP", nil) ||
      "localhost"

  config :svmm_web, SvmmWeb.Endpoint,
    url: [host: host],
    # TODO: look at notes to force HTTPS.
    # The bind address comes from LISTEN_IP (see the top of this file).
    secret_key_base: secret_key_base

  # The same secret encrypts the BMC passwords of the fencing settings.
  config :svmm, secret_key_base: secret_key_base

  # A release has no `mix phx.server`: start the endpoint (only a primary has one).
  config :svmm_web, SvmmWeb.Endpoint, server: true

  # ## Using releases
  #
  # If you are doing OTP releases, you need to instruct Phoenix
  # to start each relevant endpoint:
  #
  #     config :svmm_web, SvmmWeb.Endpoint, server: true
  #
  # Then you can assemble a release by calling `mix release`.
  # See `mix help release` for more information.

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :svmm_web, SvmmWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://plug.hexdocs.pm/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :svmm_web, SvmmWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.

  config :svmm, :dns_cluster_query, setting.("DNS_CLUSTER_QUERY", nil)

  # Node configuration - also read from svmm.conf
  # Only set if the env var is present, to avoid overwriting compile-time config (e.g. test)

  for {env_key, app_key} <- [
        # :primary or :replica
        {"NODE_ROLE", :node_role},
        # :long node name for distributed Erlang
        {"NODE_NAME", :node_name},
        # Required to communicate BEAM instances
        {"ERLANG_COOKIE", :erlang_cookie},
        # Path to the directory where the EKV database is stored
        {"EKV_DATA_DIR", :ekv_data_dir}
      ] do
    if value = setting.(env_key, nil) do
      config :svmm, [{app_key, value}]
    end
  end
end
