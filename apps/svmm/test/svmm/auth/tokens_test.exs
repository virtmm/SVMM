defmodule Svmm.Auth.TokensTest do
  use ExUnit.Case, async: false

  alias Svmm.Auth.Tokens

  setup do
    user = "tok-" <> Base.encode16(:crypto.strong_rand_bytes(4), case: :lower)
    on_exit(fn -> Tokens.revoke_all(user) end)
    %{user: user}
  end

  test "a token authenticates and only its hash is stored", %{user: user} do
    {:ok, secret, record} = Tokens.create(user, %{name: "ci", role: "power_user"})
    assert "svmm_" <> _ = secret
    assert {:ok, %{id: id, username: ^user, role: "power_user"}} = Tokens.authenticate(secret)
    assert id == record.id
    refute inspect(Tokens.get(id)) =~ secret
  end

  test "wrong secret, unknown id and malformed tokens are refused", %{user: user} do
    {:ok, secret, record} = Tokens.create(user, %{name: "ci"})
    wrong = "svmm_#{record.id}_nope"
    assert {:error, :invalid_token} = Tokens.authenticate(wrong)
    assert {:error, :invalid_token} = Tokens.authenticate("svmm_0000000000000000_#{secret}")
    assert {:error, :invalid_token} = Tokens.authenticate("bearer")
    assert {:error, :invalid_token} = Tokens.authenticate(nil)
  end

  test "expiry and revocation", %{user: user} do
    now = DateTime.utc_now()
    {:ok, secret, record} = Tokens.create(user, %{name: "short", expires_in_days: 1}, now)
    assert {:ok, _} = Tokens.authenticate(secret, DateTime.add(now, 3600))
    assert {:error, :expired} = Tokens.authenticate(secret, DateTime.add(now, 2 * 86_400))

    {:ok, forever, _} = Tokens.create(user, %{name: "forever", expires_in_days: nil})
    assert {:ok, _} = Tokens.authenticate(forever, DateTime.add(now, 3650 * 86_400))

    Tokens.revoke(record.id)
    assert {:error, :invalid_token} = Tokens.authenticate(secret)
  end

  test "invalid attributes are refused", %{user: user} do
    assert {:error, :invalid} = Tokens.create(user, %{name: "  "})
    assert {:error, :invalid} = Tokens.create(user, %{name: "x", role: "root"})
    assert {:error, :invalid} = Tokens.create(user, %{name: "x", expires_in_days: 0})
  end

  test "the last use is remembered, but not on every request", %{user: user} do
    now = DateTime.utc_now()
    {:ok, secret, record} = Tokens.create(user, %{name: "x"})
    {:ok, first} = Tokens.authenticate(secret, now)
    assert first.last_used_at == now
    {:ok, _} = Tokens.authenticate(secret, DateTime.add(now, 5))
    assert Tokens.get(record.id).last_used_at == now
    {:ok, _} = Tokens.authenticate(secret, DateTime.add(now, 120))
    assert Tokens.get(record.id).last_used_at == DateTime.add(now, 120)
  end

  test "list is per user and revoke_all removes them", %{user: user} do
    {:ok, _, _} = Tokens.create(user, %{name: "a"})
    {:ok, _, _} = Tokens.create(user, %{name: "b"})
    assert length(Tokens.list(user)) == 2
    assert Tokens.list("nobody") == []
    :ok = Tokens.revoke_all(user)
    assert Tokens.list(user) == []
  end
end
