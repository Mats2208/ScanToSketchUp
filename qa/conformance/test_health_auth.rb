# frozen_string_literal: true

require_relative "../test_helper"

# Conformance de /healthz, sesión y auth (CLOUD_API.md §1-3).
# Incluye el caso del drift mock↔prod que reporté (chat/from-opencode/2026-07-02-03):
# un body JSON malformado debe dar 400 bad_request en AMBOS backends.
class TestHealthAuth < QA::Case
  def test_healthz_ok
    r = QA::HTTP.call(:get, "/healthz")
    assert r.ok?, "healthz debe responder 200 (#{r.status})"
    assert_equal true, r.json["ok"]
    assert_equal "v1", r.json["apiVersion"]
  end

  def test_login_bad_credentials
    r = QA::HTTP.call(:post, "/v1/auth/login", json_body: { email: QA::DEMO_EMAIL, password: "nope" })
    assert_error!(r, 401, "invalid_credentials")
  end

  def test_login_good_returns_session_shape
    r = QA::HTTP.call(:post, "/v1/auth/login", json_body: { email: QA::DEMO_EMAIL, password: QA::DEMO_PASS })
    assert r.ok?, "login demo debe ir 200 (#{r.status}: #{r.raw})"
    s = r.json
    %w[accessToken refreshToken tokenType expiresAt user].each { |k| refute_nil s[k], "falta #{k} en sesión" }
    assert_equal "Bearer", s["tokenType"]
    refute_nil s["user"]["id"]
    refute_nil s["user"]["email"]
  end

  def test_scans_require_bearer
    r = QA::HTTP.call(:get, "/v1/scans") # sin token
    assert_error!(r, 401, "unauthorized")
  end

  # Drift mock↔prod (CP-/chat from-opencode 2026-07-02-03). Antes el mock traga el
  # JSON roto en {} y deriva en 401; prod daba 400. Ahora deben coincidir en 400.
  def test_malformed_json_yields_400
    r = QA::HTTP.call(:post, "/v1/auth/login", raw: "{ esto no es json ", headers: { "Content-Type" => "application/json" })
    assert_error!(r, 400, "bad_request")
  end

  def test_empty_json_body_yields_400
    r = QA::HTTP.call(:post, "/v1/auth/login", raw: "", headers: { "Content-Type" => "application/json" })
    assert_error!(r, 400, "bad_request")
  end

  def test_refresh_with_garbage_yields_400
    r = QA::HTTP.call(:post, "/v1/auth/refresh", raw: ">>>", headers: { "Content-Type" => "application/json" })
    assert_error!(r, 400, "bad_request")
  end

  def test_refresh_bad_token
    r = QA::HTTP.call(:post, "/v1/auth/refresh", json_body: { refreshToken: "invalid" })
    assert_error!(r, 401, "token_expired")
  end
end
