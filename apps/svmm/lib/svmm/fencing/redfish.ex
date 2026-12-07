defmodule Svmm.Fencing.Redfish do
  @moduledoc """
  Power control through a Redfish service (iDRAC, iLO, OpenBMC, ...).

  Basic authentication over HTTPS. The computer system is the first of `/redfish/v1/Systems`,
  which is what a BMC of one server has. Options for the HTTP client can be added with
  `config :svmm, :fencing_req_options` (the tests use it to answer without a network).
  """

  @timeout 10_000

  @resets %{on: "On", off: "ForceOff", reset: "ForceRestart", cycle: "PowerCycle"}

  @type config :: %{
          address: String.t(),
          username: String.t(),
          password: String.t(),
          verify_tls: boolean()
        }

  @doc "The power state, `:on`, `:off` or the text the BMC gave (`\"PoweringOn\"`)."
  @spec status(config()) :: {:ok, :on | :off | String.t()} | {:error, term()}
  def status(cfg) do
    with {:ok, system} <- system_path(cfg),
         {:ok, %{"PowerState" => state}} <- get(cfg, system) do
      {:ok, normalize(state)}
    else
      {:ok, _no_state} -> {:error, {:unexpected, "the system reports no PowerState"}}
      {:error, _} = error -> error
    end
  end

  @doc "Sends `:on`, `:off` (forced), `:reset` (forced restart) or `:cycle`."
  @spec power(config(), :on | :off | :reset | :cycle) :: :ok | {:error, term()}
  def power(cfg, action) when is_map_key(@resets, action) do
    with {:ok, system} <- system_path(cfg),
         {:ok, _body} <-
           request(cfg, :post, system <> "/Actions/ComputerSystem.Reset",
             json: %{"ResetType" => Map.fetch!(@resets, action)}
           ) do
      :ok
    end
  end

  defp normalize("On"), do: :on
  defp normalize("Off"), do: :off
  defp normalize(other), do: to_string(other)

  defp system_path(cfg) do
    case get(cfg, "/redfish/v1/Systems") do
      {:ok, %{"Members" => [%{"@odata.id" => path} | _]}} -> {:ok, path}
      {:ok, _} -> {:error, {:unexpected, "the BMC lists no computer system"}}
      {:error, _} = error -> error
    end
  end

  defp get(cfg, path), do: request(cfg, :get, path, [])

  defp request(cfg, method, path, opts) do
    req = client(cfg)

    case Req.request(req, [method: method, url: path] ++ opts) do
      {:ok, %Req.Response{status: status, body: body}} when status in 200..299 ->
        {:ok, if(is_map(body), do: body, else: %{})}

      {:ok, %Req.Response{status: status}} when status in [401, 403] ->
        {:error, :unauthorized}

      {:ok, %Req.Response{status: status}} ->
        {:error, {:http, status}}

      {:error, exception} ->
        {:error, {:unreachable, Exception.message(exception)}}
    end
  end

  defp client(cfg) do
    [
      base_url: base_url(cfg.address),
      auth: {:basic, cfg.username <> ":" <> cfg.password},
      retry: false,
      receive_timeout: @timeout,
      connect_options: [timeout: @timeout, transport_opts: tls(cfg.verify_tls)]
    ]
    |> Keyword.merge(Application.get_env(:svmm, :fencing_req_options, []))
    |> Req.new()
  end

  defp tls(true), do: []
  defp tls(false), do: [verify: :verify_none]

  defp base_url("http" <> _ = url), do: url
  defp base_url(address), do: "https://" <> address
end
