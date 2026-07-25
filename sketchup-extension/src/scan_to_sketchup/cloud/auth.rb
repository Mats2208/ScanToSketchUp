# frozen_string_literal: true

require_relative "http_client"
require_relative "session"
require_relative "../settings/settings"

module ScanToSketchUp
  module Cloud
    # Authentication against the /v1 cloud API, with session persistence through
    # Settings. Handlers pass an explicit +client+ (an HttpClient) so this is
    # testable with a fake transport; at runtime it defaults to one built from
    # Settings.server_url.
    module Auth
      NotSignedInError = Class.new(StandardError)

      module_function

      def login(email, password, client: default_client)
        data = client.post_json("/v1/auth/login", { email: email, password: password })
        session = Session.from_response(data)
        persist(session)
        session
      end

      def refresh(session: current_session, client: default_client)
        raise NotSignedInError, "no hay sesión para refrescar" unless session

        data = client.post_json("/v1/auth/refresh", { refreshToken: session.refresh_token })
        new_session = Session.from_response(data)
        persist(new_session)
        new_session
      end

      def logout(client: default_client)
        session = current_session
        if session
          begin
            client.post_empty("/v1/auth/logout", token: session.access_token)
          rescue HttpClient::Error
            # Best-effort server-side revoke; always clear locally.
          end
        end
        Settings.clear_cloud_session!
      end

      # --- SSO web (loopback + PKCE): Google / Apple ---------------------------
      #
      # Google and Apple share ONE flow; only the /v1/auth/<provider>/* path
      # differs. The backend exposes /start (authorization URL) and /token (code
      # exchange) identically for both, and the PKCE round-trip is
      # provider-agnostic (CLOUD_API.md §3). Parametrize instead of duplicating.
      SSO_PROVIDERS = %w[google apple].freeze

      # Asks the backend for the provider authorization URL to open in the browser.
      def sso_authorization_url(provider, redirect_uri:, challenge:, state:, client: default_client)
        data = client.get_json(
          "/v1/auth/#{sso_provider(provider)}/start",
          query: { redirect_uri: redirect_uri, code_challenge: challenge, code_challenge_method: "s256", state: state }
        )
        data["authorizationUrl"]
      end

      # Exchanges the authorization code (captured by the loopback) for a session.
      def complete_sso(provider, code:, verifier:, redirect_uri:, client: default_client)
        data = client.post_json(
          "/v1/auth/#{sso_provider(provider)}/token",
          { code: code, codeVerifier: verifier, redirectUri: redirect_uri }
        )
        session = Session.from_response(data)
        persist(session)
        session
      end

      # Whitelists the provider so a bad value builds a path to a known-good
      # endpoint (or raises) instead of hitting an arbitrary /v1/auth/<x>/* URL.
      def sso_provider(provider)
        name = provider.to_s
        raise ArgumentError, "proveedor SSO no soportado: #{provider.inspect}" unless SSO_PROVIDERS.include?(name)

        name
      end

      def current_session
        hash = Settings.cloud_session
        hash && Session.from_h(hash)
      end

      # Returns a valid session, refreshing if it is about to expire. Returns nil
      # when signed out or when a refresh fails (session is cleared in that case).
      #
      # The client is resolved in the BODY, not as a default argument: Ruby evaluates
      # default arguments outside the method-level `rescue`, so `default_client`
      # raising NotConfiguredError there would bypass it. Resolving it after the
      # signed-out check also means an installation with no server configured reports
      # "not signed in" rather than raising — which is the truth, and the caller
      # already handles nil.
      def ensure_fresh(client: nil)
        session = current_session
        return nil unless session
        return session unless session.expires_soon?

        refresh(session: session, client: client || default_client)
      rescue HttpClient::ApiError
        Settings.clear_cloud_session!
        nil
      end

      def persist(session)
        Settings.cloud_session = session.to_h
      end

      def default_client
        HttpClient.new(Settings.server_url)
      end
    end
  end
end
