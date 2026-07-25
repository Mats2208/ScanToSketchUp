# frozen_string_literal: true

require "securerandom"
require "digest"
require "base64"

module ScanToSketchUp
  module Cloud
    # PKCE (RFC 7636) parameters for the desktop Google sign-in flow, plus a CSRF
    # state. Pure and testable. The verifier stays on the client; only the
    # challenge travels to the authorization server.
    module Pkce
      module_function

      def generate
        verifier = SecureRandom.urlsafe_base64(64).tr("=", "") # 43-128 chars, url-safe
        {
          verifier: verifier,
          challenge: challenge_for(verifier),
          method: "s256",
          state: SecureRandom.urlsafe_base64(24).tr("=", "")
        }
      end

      # base64url(SHA256(verifier)) without padding, per RFC 7636 S256.
      def challenge_for(verifier)
        Base64.urlsafe_encode64(Digest::SHA256.digest(verifier), padding: false)
      end
    end
  end
end
