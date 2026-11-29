defmodule SvmmWeb.XmlHighlightTest do
  use ExUnit.Case, async: true

  alias SvmmWeb.{Format, XmlHighlight}

  defp html(xml), do: xml |> XmlHighlight.to_safe_html() |> Phoenix.HTML.safe_to_string()

  test "wraps tags, attributes and values" do
    out = html(~s(<domain type="kvm"><name>web</name></domain>))
    assert out =~ ~s(<span class="text-primary">&lt;domain</span>)
    assert out =~ ~s(<span class="text-secondary">type</span>)
    assert out =~ ~s(<span class="text-success">&quot;kvm&quot;</span>)
    assert out =~ "web"
  end

  test "escapes hostile content" do
    out = html(~s[<a title="<script>alert(1)</script>">&<script>x</script></a>])
    refute out =~ "<script>"
    assert out =~ "&lt;script&gt;"
    assert out =~ "&amp;"
  end

  test "comments, nil and unclosed input" do
    assert html("<!-- hi -->") =~ "italic"
    assert html(nil) == ""
    assert html("<broken") =~ "&lt;broken"
    assert html("plain text") == "plain text"
  end

  test "self-closing tags with single-quoted attributes" do
    out = html("<interface type='network'/>")
    assert out =~ "&#39;network&#39;"
    assert out =~ "/&gt;"
  end

  describe "Format" do
    test "bytes" do
      assert Format.bytes(nil) == "-"
      assert Format.bytes(0) == "-"
      assert Format.bytes(2 * 1_073_741_824) == "2.0 GiB"
      assert Format.bytes(512 * 1_048_576) == "512 MiB"
    end

    test "ago" do
      now = ~U[2026-01-01 12:00:00Z]
      assert Format.ago(nil, now) == "no contact yet"
      assert Format.ago(DateTime.add(now, -5), now) == "5s ago"
      assert Format.ago(DateTime.add(now, -120), now) == "2m ago"
      assert Format.ago(DateTime.add(now, -7200), now) == "2h ago"
      assert Format.ago(DateTime.add(now, -172_800), now) == "2d ago"
      assert Format.ago(DateTime.add(now, 30), now) == "0s ago"
    end

    test "duration" do
      assert Format.duration(45) == "45s"
      assert Format.duration(125) == "2m 5s"
      assert Format.duration(7500) == "2h 5m"
      assert Format.duration(90_000) == "1d 1h"
    end

    test "labels" do
      assert Format.state_label(:unknown_host_offline) == "unknown (host offline)"
      assert Format.state_label(:running) == "running"
      assert Format.connection_label(:system) == "system"
      assert Format.connection_label(:session) == "session"
      assert Format.connection_label(nil) == "-"
      assert Format.host_name(%{hostname: "kvm1", uuid: "u"}) == "kvm1"
      assert Format.host_name(%{hostname: "", uuid: "u"}) == "u"
    end
  end
end
