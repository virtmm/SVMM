defmodule SvmmWeb.API.AuditPlug do
  @moduledoc """
  Plug: records the request in the audit trail (`Svmm.Audit`) once its status is known. Every
  request that is not a read is recorded, and so is every refused one (401, 403), including
  the ones where nobody was identified. Controllers say what the request was with
  `SvmmWeb.API.audit/4`; without it the entry is `http.<method>` with the path.
  """
  import Plug.Conn

  @behaviour Plug

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    # The process may have served an earlier request (keep-alive).
    Process.delete(:svmm_audit)
    register_before_send(conn, &record/1)
  end

  defp record(conn) do
    if conn.method not in ["GET", "HEAD", "OPTIONS"] or conn.status in [401, 403] do
      what = Process.delete(:svmm_audit) || %{}
      principal = conn.assigns[:principal]

      Svmm.Audit.record(%{
        actor: principal && principal.username,
        via: if(principal, do: principal.via, else: :none),
        token_id: principal && principal.token_id,
        action: Map.get(what, :action, "http." <> String.downcase(conn.method)),
        target: Map.get(what, :target, conn.request_path),
        outcome: outcome(conn.status),
        status: conn.status,
        remote_ip: conn.remote_ip |> :inet.ntoa() |> to_string(),
        detail: Map.get(what, :detail, %{})
      })
    end

    conn
  end

  defp outcome(status) when status in [401, 403], do: :denied
  defp outcome(status) when status < 400, do: :ok
  defp outcome(_status), do: :error
end
