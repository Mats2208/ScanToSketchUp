# frozen_string_literal: true

require_relative "test_helper"
require "json"
require_relative File.join(SRC_DIR, "settings", "settings")
require_relative File.join(SRC_DIR, "cloud", "auth")

class TestCloudAuth < Minitest::Test
  HC = ScanToSketchUp::Cloud::HttpClient
  Auth = ScanToSketchUp::Cloud::Auth
  S = ScanToSketchUp::Settings

  class FakeTransport
    attr_reader :requests

    def initialize(&responder)
      @responder = responder
      @requests = []
    end

    def request(method, url, headers:, body:, read_timeout: nil)
      @requests << { method: method, url: url, headers: headers, body: body }
      @responder.call(method, url, headers, body)
    end
  end

  def setup
    S.store = S::MemoryStore.new
  end

  def teardown
    S.reset_store!
  end

  def resp(status, body, headers = {})
    payload = body.is_a?(String) ? body : JSON.generate(body)
    HC::Response.new(status, headers, payload)
  end

  def session_body(access: "a", refresh: "r", expires: "2030-01-01T00:00:00Z")
    { "accessToken" => access, "refreshToken" => refresh, "expiresAt" => expires,
      "user" => { "id" => "u1", "email" => "e@x.com" } }
  end

  def http(&blk)
    HC.new("http://mock", transport: FakeTransport.new(&blk))
  end

  def test_login_persists_session
    transport = FakeTransport.new do |_m, url, _h, body|
      assert_match %r{/v1/auth/login\z}, url
      assert_equal "p", JSON.parse(body)["password"]
      resp(200, session_body)
    end
    session = Auth.login("e@x.com", "p", client: HC.new("http://mock", transport: transport))
    assert_equal "a", session.access_token
    assert S.cloud_signed_in?
    assert_equal "e@x.com", S.login_email
  end

  def test_ensure_fresh_returns_nil_when_signed_out
    assert_nil Auth.ensure_fresh(client: http { |*| resp(200, {}) })
  end

  # Called with no client and no server configured (the default state of a fresh
  # install). The client used to be resolved as a DEFAULT ARGUMENT, which Ruby
  # evaluates outside the method-level rescue, so HttpClient.new("") raised
  # NotConfiguredError before the body ever ran -- turning "you are not signed in"
  # into a transport error.
  def test_ensure_fresh_signed_out_without_a_server_is_just_nil
    refute S.cloud_configured?, "the memory store should start unconfigured"
    assert_nil Auth.ensure_fresh
  end

  # But an expiring session with nowhere to refresh it IS a real problem, and must
  # surface as NotConfiguredError so with_cloud_errors can explain it. It is not an
  # ApiError, so the rescue below must not swallow it into a silent nil.
  def test_ensure_fresh_raises_not_configured_when_a_refresh_has_no_server
    S.cloud_session = { "access_token" => "a", "refresh_token" => "r",
                        "expires_at" => (Time.now - 60).utc.iso8601,
                        "email" => "e@x.com", "user_id" => "u1" }
    assert_raises(HC::NotConfiguredError) { Auth.ensure_fresh }
    assert S.cloud_signed_in?, "the session must survive: nothing proved it invalid"
  end

  def test_ensure_fresh_keeps_valid_session_without_network
    S.cloud_session = { "access_token" => "a", "refresh_token" => "r",
                        "expires_at" => (Time.now + 3600).utc.iso8601, "email" => "e@x.com", "user_id" => "u1" }
    called = false
    s = Auth.ensure_fresh(client: http { |*| called = true; resp(200, session_body) })
    refute called, "no debe llamar a la red si la sesión está fresca"
    assert_equal "a", s.access_token
  end

  def test_ensure_fresh_refreshes_when_expiring
    S.cloud_session = { "access_token" => "old", "refresh_token" => "r",
                        "expires_at" => (Time.now + 10).utc.iso8601, "email" => "e@x.com", "user_id" => "u1" }
    s = Auth.ensure_fresh(client: http do |_m, url, _h, _b|
      assert_match %r{/v1/auth/refresh\z}, url
      resp(200, session_body(access: "new"))
    end)
    assert_equal "new", s.access_token
    assert_equal "new", S.cloud_session["access_token"]
  end

  def test_ensure_fresh_clears_on_refresh_failure
    S.cloud_session = { "access_token" => "old", "refresh_token" => "r",
                        "expires_at" => (Time.now + 10).utc.iso8601, "email" => "e@x.com", "user_id" => "u1" }
    result = Auth.ensure_fresh(client: http { |*| resp(401, "error" => { "code" => "token_expired", "message" => "no" }) })
    assert_nil result
    refute S.cloud_signed_in?
  end

  def test_logout_clears_even_if_server_errors
    S.cloud_session = { "access_token" => "a", "refresh_token" => "r",
                        "expires_at" => (Time.now + 3600).utc.iso8601, "email" => "e@x.com", "user_id" => "u1" }
    Auth.logout(client: http { |*| resp(500, "error" => { "code" => "internal", "message" => "boom" }) })
    refute S.cloud_signed_in?
  end

  # --- SSO web (Google / Apple share one flow, only the path differs) ----------

  def test_sso_authorization_url_hits_provider_start_with_pkce_query
    %w[google apple].each do |provider|
      transport = FakeTransport.new do |m, url, _h, _b|
        assert_equal "GET", m
        assert_match %r{/v1/auth/#{provider}/start\?}, url
        assert_includes url, "code_challenge=chal"
        assert_includes url, "code_challenge_method=s256"
        assert_includes url, "state=st"
        resp(200, "authorizationUrl" => "https://auth/#{provider}")
      end
      url = Auth.sso_authorization_url(
        provider, redirect_uri: "http://127.0.0.1:8765/callback", challenge: "chal", state: "st",
        client: HC.new("http://mock", transport: transport)
      )
      assert_equal "https://auth/#{provider}", url
    end
  end

  def test_complete_sso_exchanges_code_and_persists_session
    %w[google apple].each do |provider|
      S.store = S::MemoryStore.new
      transport = FakeTransport.new do |m, url, _h, body|
        assert_equal "POST", m
        assert_match %r{/v1/auth/#{provider}/token\z}, url
        parsed = JSON.parse(body)
        assert_equal "the-code", parsed["code"]
        assert_equal "the-verifier", parsed["codeVerifier"]
        assert_equal "http://127.0.0.1:8765/callback", parsed["redirectUri"]
        resp(200, session_body(access: "ac-#{provider}"))
      end
      session = Auth.complete_sso(
        provider, code: "the-code", verifier: "the-verifier", redirect_uri: "http://127.0.0.1:8765/callback",
        client: HC.new("http://mock", transport: transport)
      )
      assert_equal "ac-#{provider}", session.access_token
      assert S.cloud_signed_in?
    end
  end

  # An unknown provider must not build a request to an arbitrary /v1/auth/<x>/*
  # path — reject before any network call.
  def test_sso_rejects_unknown_provider
    called = false
    client = http { |*| called = true; resp(200, {}) }
    assert_raises(ArgumentError) { Auth.sso_authorization_url("evil", redirect_uri: "r", challenge: "c", state: "s", client: client) }
    assert_raises(ArgumentError) { Auth.complete_sso("evil", code: "c", verifier: "v", redirect_uri: "r", client: client) }
    refute called, "no debe tocar la red con un proveedor inválido"
  end
end
