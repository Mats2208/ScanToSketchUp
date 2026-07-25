# frozen_string_literal: true

require_relative "test_helper"
require_relative File.join(SRC_DIR, "cloud", "session")

class TestCloudSession < Minitest::Test
  Session = ScanToSketchUp::Cloud::Session

  def sample
    Session.from_response(
      "accessToken" => "a", "refreshToken" => "r",
      "expiresAt" => "2030-01-01T00:00:00Z",
      "user" => { "id" => "u1", "email" => "e@x.com" }
    )
  end

  def test_from_response_parses_camel_case
    s = sample
    assert_equal "a", s.access_token
    assert_equal "r", s.refresh_token
    assert_equal "u1", s.user_id
    assert_equal "e@x.com", s.email
    assert_instance_of Time, s.expires_at
  end

  def test_to_h_roundtrip
    s = sample
    s2 = Session.from_h(s.to_h)
    assert_equal s.access_token, s2.access_token
    assert_equal s.refresh_token, s2.refresh_token
    assert_equal s.email, s2.email
    assert_equal s.expires_at.to_i, s2.expires_at.to_i
  end

  def test_expired
    s = Session.new(access_token: "a", refresh_token: "r",
                    expires_at: Time.utc(2030, 1, 1), email: nil, user_id: nil)
    assert s.expired?(Time.utc(2031))
    refute s.expired?(Time.utc(2029))
  end

  def test_expires_soon_uses_skew
    exp = Time.utc(2030, 1, 1)
    s = Session.new(access_token: "a", refresh_token: "r", expires_at: exp, email: nil, user_id: nil)
    assert s.expires_soon?(60, exp - 30)      # within the 60s skew window
    refute s.expires_soon?(60, exp - 3600)    # an hour out, still fresh
  end

  def test_nil_expiry_is_treated_as_expired
    s = Session.new(access_token: "a", refresh_token: "r", expires_at: nil, email: nil, user_id: nil)
    assert s.expired?
    assert s.expires_soon?
  end
end
