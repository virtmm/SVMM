defmodule Svmm.Auth.PolicyTest do
  use ExUnit.Case, async: true

  alias Svmm.Auth.Policy

  defp user(roles, clusters \\ []), do: %{username: "u", roles: roles, clusters: clusters}

  test "the legacy role name operator is a power user" do
    assert Policy.principal(user(["operator"])).role == "power_user"
  end

  test "roles are ordered" do
    viewer = Policy.principal(user(["viewer"]))
    operator = Policy.principal(user(["power_user"]))
    admin = Policy.principal(user(["admin"]))

    assert Policy.allowed?(viewer, :view)
    refute Policy.allowed?(viewer, :read)
    refute Policy.allowed?(viewer, :operate)
    assert Policy.allowed?(operator, :read) and Policy.allowed?(operator, :operate)
    assert Policy.allowed?(operator, :manage)
    refute Policy.allowed?(operator, :admin)
    assert Policy.allowed?(admin, :manage) and Policy.allowed?(admin, :admin)
  end

  test "a user with several roles has the highest; unknown roles count for nothing" do
    assert Policy.principal(user(["viewer", "power_user"])).role == "power_user"
    nobody = Policy.principal(user(["wizard"]))
    assert nobody.role == nil
    refute Policy.allowed?(nobody, :read)
  end

  test "a token can lower the role, never raise it" do
    assert Policy.principal(user(["admin"]), %{id: "t", role: "viewer"}).role == "viewer"
    assert Policy.principal(user(["viewer"]), %{id: "t", role: "admin"}).role == "viewer"
    assert Policy.principal(user(["power_user"]), %{id: "t", role: "power_user"}).via == :token
    assert Policy.principal(user(["power_user"])).via == :session
  end

  test "admins see every cluster, others only theirs, and nobody but admins unassigned hosts" do
    admin = Policy.principal(user(["admin"]))
    op = Policy.principal(user(["power_user"], ["a"]), %{id: "t", role: "power_user"})

    assert Policy.sees_cluster?(admin, "x") and Policy.sees_cluster?(admin, nil)
    assert Policy.sees_cluster?(op, "a")
    refute Policy.sees_cluster?(op, "b")
    refute Policy.sees_cluster?(op, nil)
    # A token of an admin keeps the admin's reach even with a lower role.
    assert Policy.sees_cluster?(
             Policy.principal(user(["admin"]), %{id: "t", role: "viewer"}),
             "z"
           )
  end
end
