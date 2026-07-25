# frozen_string_literal: true

require_relative "test_helper"
require "digest"
require "base64"
require_relative File.join(SRC_DIR, "cloud", "pkce")

class TestCloudPkce < Minitest::Test
  P = ScanToSketchUp::Cloud::Pkce

  def test_generate_shape
    g = P.generate
    assert g[:verifier].length.between?(43, 128), "verifier fuera de rango RFC 7636"
    assert_equal "s256", g[:method]
    refute_empty g[:state]
    assert_equal P.challenge_for(g[:verifier]), g[:challenge]
  end

  def test_challenge_is_base64url_sha256_without_padding
    v = "test-verifier-123"
    expected = Base64.urlsafe_encode64(Digest::SHA256.digest(v), padding: false)
    assert_equal expected, P.challenge_for(v)
    refute_includes P.challenge_for(v), "="
    refute_includes P.challenge_for(v), "+"
    refute_includes P.challenge_for(v), "/"
  end

  def test_values_are_unique
    a = P.generate
    b = P.generate
    refute_equal a[:verifier], b[:verifier]
    refute_equal a[:state], b[:state]
  end
end
