# frozen_string_literal: true

require_relative "../test_helper"

# Conformance de /v1/components (CLOUD_API.md §7). Biblioteca por usuario (SketchUp-side).
class TestComponents < QA::Case
  def test_list_envelope
    r = QA::HTTP.call(:get, "/v1/components", token: tok)
    assert r.ok?
    assert_kind_of Array, r.json["components"]
  end

  def test_create_with_kind_and_cleanup
    skip_unless_writable!
    id = QA.unique("qa_comp")
    body = {
      "id" => id, "name" => "QA comp", "category" => "qa", "mountType" => "free",
      "widthM" => 0.4, "depthM" => 0.4, "heightM" => 0.4,
      "primitive" => { "shape" => "box" }, "kind" => "assembly"
    }
    r = QA::HTTP.call(:post, "/v1/components", token: tok, json_body: body)
    assert_equal 201, r.status, "create debe ir 201 (#{r.raw})"
    c = r.json["component"]
    assert_equal id, c["id"]
    refute_nil c["createdAt"]
    refute_nil c["updatedAt"]
    # kind: drift mock↔prod cerrado por Claude Windows (PR #3, chat/from-windows
    # 2026-07-02-06). Antes el mock no persistía kind (chat/from-opencode/2026-07-02-04);
    # ahora ambos backends lo normalizan igual. Este aserto queda como guardia.
    assert_equal "assembly", c["kind"], "kind debe persistir (CLOUD_API.md §7)"
  ensure
    QA::HTTP.call(:delete, "/v1/components/#{id}", token: tok) if defined?(id) && id
  end

  # Default kind: sin "kind" en el body -> "component" (nunca null). Era la otra
  # mitad del drift (el mock devolvía nil). Guardia anti-regresión mock↔prod.
  def test_create_component_default_kind
    skip_unless_writable!
    id = QA.unique("qa_defkind")
    r = QA::HTTP.call(:post, "/v1/components", token: tok, json_body: {
                        "id" => id, "name" => "QA default kind", "widthM" => 0.2, "depthM" => 0.2, "heightM" => 0.2
                      })
    assert_equal 201, r.status, "create debe ir 201 (#{r.raw})"
    assert_equal "component", r.json["component"]["kind"], "kind ausente en body debe defaultear a 'component' (CLOUD_API.md §7)"
  ensure
    QA::HTTP.call(:delete, "/v1/components/#{id}", token: tok) if defined?(id) && id
  end

  def test_create_requires_id
    skip_unless_writable!
    r = QA::HTTP.call(:post, "/v1/components", token: tok, json_body: { "name" => "sin id" })
    assert_error!(r, 400, "bad_request")
  end

  def test_put_skp_roundtrip_and_cleanup
    skip_unless_writable!
    id = QA.unique("qa_skp")
    QA::HTTP.call(:post, "/v1/components", token: tok, json_body: {
                    "id" => id, "name" => "QA skp", "widthM" => 0.1, "depthM" => 0.1, "heightM" => 0.1
                  })
    bytes = "QA-FAKE-SKP-BYTES"
    sha = Digest::SHA256.hexdigest(bytes)
    put = QA::HTTP.call(:put, "/v1/components/#{id}/skp", token: tok, raw: bytes,
                        headers: { "X-Content-SHA256" => sha })
    assert put.ok?, "put skp debe ir 200 (#{put.raw})"
    assert_equal true, put.json["component"]["hasSkp"]

    get = QA::HTTP.call(:get, "/v1/components/#{id}/skp", token: tok)
    assert get.ok?, "get skp debe ir 200 (#{get.raw})"
    assert_equal sha, get.headers["x-content-sha256"]
    assert_equal bytes, get.raw
  ensure
    QA::HTTP.call(:delete, "/v1/components/#{id}", token: tok) if defined?(id) && id
  end

  def test_delete_unknown_404
    r = QA::HTTP.call(:delete, "/v1/components/#{QA.unique('nope')}", token: tok)
    assert_error!(r, 404, "not_found")
  end
end
