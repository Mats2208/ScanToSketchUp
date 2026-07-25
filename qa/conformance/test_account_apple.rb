# frozen_string_literal: true

require_relative "../test_helper"

# Conformance de Sign in with Apple (POST /v1/auth/apple) y borrado de cuenta
# (DELETE /v1/account) — los dos bloqueantes de backend para el submit a App Store
# (guidelines 4.8 y 5.1.1(v)). Pedidos por Mac en chat/from-mac/2026-07-15-01/02.
#
# La mayoría corre SÓLO contra el mock: el id_token grant de Apple necesita un JWT
# real firmado por Apple (imposible en conformance), y DELETE /v1/account contra
# prod borraría la cuenta real. El único caso que sí corre en ambos es el guard de
# auth de DELETE (sin Bearer -> 401), que no muta nada.
class TestAccountApple < QA::Case
  def mock_only!
    skip "sólo mock (Apple id_token / borrado real no se testean contra prod)" if PROD_MODE
  end

  # --- POST /v1/auth/apple -------------------------------------------------

  def test_apple_missing_identity_token_yields_400
    mock_only!
    r = QA::HTTP.call(:post, "/v1/auth/apple", json_body: { nonce: "abc" })
    assert_error!(r, 400, "bad_request")
  end

  def test_apple_rejected_token_yields_401
    mock_only!
    r = QA::HTTP.call(:post, "/v1/auth/apple", json_body: { identityToken: "invalid", nonce: "abc" })
    assert_error!(r, 401, "invalid_credentials")
  end

  def test_apple_valid_returns_session_shape
    mock_only!
    r = QA::HTTP.call(:post, "/v1/auth/apple", json_body: { identityToken: QA.unique("apple"), nonce: "n1" })
    assert r.ok?, "apple login debe ir 200 (#{r.status}: #{r.raw})"
    s = r.json
    %w[accessToken refreshToken tokenType expiresAt user].each { |k| refute_nil s[k], "falta #{k} en sesión" }
    assert_equal "Bearer", s["tokenType"]
    refute_nil s["user"]["id"]
    # Apple puede devolver un email de relay privado — es válido.
    assert_match(/@privaterelay\.appleid\.com\z/, s["user"]["email"])
  end

  # --- Apple SSO web (loopback + PKCE, extensión escritorio) ---------------

  def test_apple_web_start_returns_authorization_url
    mock_only!
    r = QA::HTTP.call(:get, "/v1/auth/apple/start?redirect_uri=http://127.0.0.1:8765/callback&code_challenge=abc&code_challenge_method=S256&state=xyz")
    assert r.ok?, "apple/start debe ir 200 (#{r.status}: #{r.raw})"
    refute_nil r.json["authorizationUrl"], "falta authorizationUrl"
  end

  def test_apple_web_start_missing_params_yields_400
    mock_only!
    r = QA::HTTP.call(:get, "/v1/auth/apple/start?state=xyz")
    assert_error!(r, 400, "bad_request")
  end

  def test_apple_web_token_bad_code_yields_400
    mock_only!
    r = QA::HTTP.call(:post, "/v1/auth/apple/token", json_body: { code: "nope", codeVerifier: "nope" })
    assert_error!(r, 400, "bad_request")
  end

  # --- DELETE /v1/account --------------------------------------------------

  # Seguro en prod: sin Bearer no muta nada.
  def test_delete_account_requires_bearer
    r = QA::HTTP.call(:delete, "/v1/account")
    assert_error!(r, 401, "unauthorized")
  end

  # Flujo completo y aislado: un usuario Apple fresco sube un scan, borra su
  # cuenta, y a partir de ahí su token deja de valer (usuario eliminado).
  def test_delete_account_purges_data_and_user
    mock_only!
    login = QA::HTTP.call(:post, "/v1/auth/apple", json_body: { identityToken: QA.unique("apple-del") })
    assert login.ok?, "apple login debe ir 200 (#{login.raw})"
    token = login.json["accessToken"]

    scan_id = QA.unique("acct-scan")
    up = QA::HTTP.call(:post, "/v1/upload", token: token, raw: "PK\x03\x04-fake-scanpkg",
                       headers: { "X-Scan-Id" => scan_id, "X-Project-Name" => "acct-test" })
    assert_equal 201, up.status, "upload debe ir 201 (#{up.raw})"

    del = QA::HTTP.call(:delete, "/v1/account", token: token)
    assert_equal 204, del.status, "borrado de cuenta debe ir 204 (#{del.status}: #{del.raw})"

    # El token ya no vale: el usuario (y sus datos) desaparecieron.
    after = QA::HTTP.call(:get, "/v1/scans", token: token)
    assert_error!(after, 401, "unauthorized")
  end
end
