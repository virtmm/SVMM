defmodule SvmmWeb.AccountTokensLiveTest do
  use SvmmWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Svmm.Auth.Tokens

  setup [:register_and_log_in]

  setup %{user: user} do
    on_exit(fn ->
      Tokens.revoke_all(user)

      for {key, _v, _vsn} <- Enum.to_list(EKV.scan(:svmm_cluster, "audit/")),
          do: EKV.delete(:svmm_cluster, key)
    end)
  end

  test "creating a token shows the secret once and it works on the API", %{conn: conn, user: user} do
    {:ok, view, _} = live(conn, ~p"/account/tokens")
    assert has_element?(view, "#tokens-empty")

    view
    |> form("#token-form", token: %{name: "ci", role: "viewer", days: "30"})
    |> render_submit()

    assert has_element?(view, "#new-token")

    secret =
      view
      |> element("#new-token")
      |> render()
      |> then(&Regex.run(~r/svmm_[0-9a-f]{16}_[\w-]+/, &1))
      |> hd()

    assert {:ok, %{username: ^user}} = Tokens.authenticate(secret)
    assert has_element?(view, "#tokens")
  end

  test "a role above your own is refused, a blank name too" do
    %{conn: conn} = log_in_as(build_conn(), ["viewer"], [])
    {:ok, view, _} = live(conn, ~p"/account/tokens")

    render_submit(view, "create", %{"token" => %{"name" => "x", "role" => "admin", "days" => "1"}})

    assert has_element?(view, "#token-error", "above your own")

    view |> form("#token-form", token: %{name: "", role: "viewer", days: "1"}) |> render_submit()
    assert has_element?(view, "#token-error", "name")
    refute has_element?(view, "#new-token")
  end

  test "revoking removes the token, and only your own", %{conn: conn, user: user} do
    {:ok, _, mine} = Tokens.create(user, %{name: "mine"})
    {:ok, _, theirs} = Tokens.create("someone-else", %{name: "theirs"})
    on_exit(fn -> Tokens.revoke(theirs.id) end)

    {:ok, view, _} = live(conn, ~p"/account/tokens")
    view |> element("#revoke-#{mine.id}") |> render_click()
    assert Tokens.get(mine.id) == nil

    render_click(view, "revoke", %{"id" => theirs.id})
    assert Tokens.get(theirs.id)
  end
end
