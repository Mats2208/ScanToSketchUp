# frozen_string_literal: true

require "time"

module ScanToSketchUp
  module Cloud
    # Immutable value object for an authenticated cloud session. Pure (no HTTP,
    # no SketchUp), so it is fully unit-testable. `expires_at` is a Time.
    #
    # Two parse entry points:
    #   from_response - the /v1 session shape (accessToken, refreshToken,
    #                   expiresAt(ISO-8601), user:{id,email}).
    #   from_h        - the persisted shape written by to_h (snake_case).
    class Session
      attr_reader :access_token, :refresh_token, :expires_at, :email, :user_id

      def initialize(access_token:, refresh_token:, expires_at:, email:, user_id:)
        @access_token = access_token
        @refresh_token = refresh_token
        @expires_at = coerce_time(expires_at)
        @email = email
        @user_id = user_id
      end

      # Parses the API session envelope (camelCase). See CLOUD_API.md §2.
      def self.from_response(hash)
        user = hash["user"] || hash[:user] || {}
        new(
          access_token: hash["accessToken"] || hash[:accessToken],
          refresh_token: hash["refreshToken"] || hash[:refreshToken],
          expires_at: hash["expiresAt"] || hash[:expiresAt],
          email: user["email"] || user[:email],
          user_id: user["id"] || user[:id]
        )
      end

      # Parses the persisted shape (as written by to_h).
      def self.from_h(hash)
        new(
          access_token: hash["access_token"] || hash[:access_token],
          refresh_token: hash["refresh_token"] || hash[:refresh_token],
          expires_at: hash["expires_at"] || hash[:expires_at],
          email: hash["email"] || hash[:email],
          user_id: hash["user_id"] || hash[:user_id]
        )
      end

      # Persisted form (goes into Settings.cloud_session, JSON-encoded).
      def to_h
        {
          "access_token" => access_token,
          "refresh_token" => refresh_token,
          "expires_at" => (expires_at ? expires_at.utc.iso8601 : nil),
          "email" => email,
          "user_id" => user_id
        }
      end

      def expired?(now = Time.now)
        return true if expires_at.nil?

        now >= expires_at
      end

      # True when the token is expired or within +skew+ seconds of expiring. The
      # client refreshes on this (tolerates clock skew), not on exact expiry.
      def expires_soon?(skew = 60, now = Time.now)
        return true if expires_at.nil?

        now + skew >= expires_at
      end

      private

      def coerce_time(value)
        return value if value.is_a?(Time)
        return nil if value.nil? || value.to_s.empty?

        Time.parse(value.to_s)
      rescue ArgumentError
        nil
      end
    end
  end
end
