defmodule Svmm.Auth.Policy do
  @moduledoc """
  What a caller may do. One place for the REST API (and, later, the UI).

  Roles are ordered `viewer` < `power_user` < `admin`:

    * `viewer` (`:view`): sees VMs and opens their console, nothing else
    * `power_user` (`:read`, `:operate`, `:manage`): everything on the clusters an admin
      selected: hosts, volumes, create and delete VMs, edit XML, power actions, CD-ROM media
    * `admin` (`:admin`): every cluster, plus users (and which clusters they get), clusters,
      host assignment, tokens of others and the audit trail

  A viewer or power user sees only the clusters the admin gave them (`clusters` of the user).
  A host that belongs to no cluster is seen by admins only.

  A *principal* is the caller after authentication. A token can only lower the role of its
  user: the effective role is the lower of the two. The old role name `operator` is read as
  `power_user`.
  """

  @ranks %{"viewer" => 1, "power_user" => 2, "admin" => 3}
  @needs %{view: 1, read: 2, operate: 2, manage: 2, admin: 3}
  @legacy %{"operator" => "power_user"}

  @type principal :: %{
          username: String.t(),
          role: String.t() | nil,
          clusters: :all | [String.t()],
          via: :token | :session,
          token_id: String.t() | nil
        }

  @doc "The role names, lowest first."
  @spec roles() :: [String.t()]
  def roles, do: ["viewer", "power_user", "admin"]

  @doc "The principal of an authenticated user, narrowed by the token they used (if any)."
  @spec principal(Svmm.Auth.user(), map() | nil) :: principal()
  def principal(user, token \\ nil) do
    user_rank = user.roles |> Enum.map(&rank/1) |> Enum.max(fn -> 0 end)
    rank = if token, do: min(user_rank, rank(token.role)), else: user_rank

    %{
      username: user.username,
      role: Enum.find_value(@ranks, fn {name, r} -> if r == rank, do: name end),
      clusters: if("admin" in user.roles, do: :all, else: Map.get(user, :clusters, [])),
      via: if(token, do: :token, else: :session),
      token_id: token && token.id
    }
  end

  defp rank(role), do: Map.get(@ranks, Map.get(@legacy, role, role), 0)

  @doc "Whether the principal's role allows `permission`."
  @spec allowed?(principal(), :view | :read | :operate | :manage | :admin) :: boolean()
  def allowed?(%{role: role}, permission) when is_binary(role),
    do: Map.fetch!(@ranks, role) >= Map.fetch!(@needs, permission)

  def allowed?(_principal, _permission), do: false

  @doc "Whether the principal may see what belongs to `cluster_id` (nil: no cluster)."
  @spec sees_cluster?(principal(), String.t() | nil) :: boolean()
  def sees_cluster?(%{clusters: :all}, _cluster_id), do: true
  def sees_cluster?(_principal, nil), do: false
  def sees_cluster?(%{clusters: ids}, cluster_id), do: cluster_id in ids
end
