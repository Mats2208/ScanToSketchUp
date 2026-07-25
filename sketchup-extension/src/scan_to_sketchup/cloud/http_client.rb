# frozen_string_literal: true

require "net/http"
require "uri"
require "json"

module ScanToSketchUp
  module Cloud
    # Thin HTTP client for the /v1 cloud API over stdlib net/http. The transport
    # is injectable (constructor arg) so the request-building / response-handling
    # logic is unit-testable with a fake transport, without a live server.
    #
    # A transport must respond to:
    #   request(method, url, headers:, body:, read_timeout: nil) -> Response(status, headers, body)
    # (+read_timeout+ is a per-request override for large transfers.)
    class HttpClient
      Response = Struct.new(:status, :headers, :body)

      # API calls fail fast (read_timeout: 15); large binary transfers get this.
      LONG_READ_TIMEOUT = 120

      Error = Class.new(StandardError)

      # No backend configured for this installation. This project ships no shared
      # server: each install points at its own (Settings -> Servidor, or
      # docs/selfhost/). Raised at construction so a misconfigured install fails
      # with something legible instead of building a request against "" and dying
      # inside net/http with "no host given".
      NotConfiguredError = Class.new(Error)

      # Raised on any non-2xx response, carrying the API error envelope.
      class ApiError < Error
        attr_reader :status, :code

        def initialize(status, code, message)
          @status = status
          @code = code
          super("[#{status} #{code}] #{message}")
        end
      end

      def initialize(base_url, transport: nil, open_timeout: nil, read_timeout: nil)
        normalized = base_url.to_s.strip.sub(%r{/+\z}, "")
        if normalized.empty?
          raise NotConfiguredError,
                "No hay un servidor configurado. Abrí Configuración -> Servidor y pegá " \
                "la URL de tu backend (guía: docs/selfhost/)."
        end
        @base_url = normalized
        @transport =
          if transport
            transport
          elsif open_timeout || read_timeout
            NetHttpTransport.new(open_timeout: open_timeout || 5, read_timeout: read_timeout || 15)
          else
            # Shared transport so the keep-alive pool actually spans UI actions
            # (each Cloud::Client used to get a throwaway transport = zero reuse).
            NetHttpTransport.shared
          end
      end

      def get_json(path, token: nil, query: nil)
        res = @transport.request("GET", url(path, query), headers: headers(token), body: nil)
        parse_json(res)
      end

      # --- async GET (BLG-17) ------------------------------------------------

      # GET without blocking SketchUp's UI thread, via Sketchup::Http::Request —
      # SketchUp's NATIVE async HTTP: the transfer runs on SketchUp's own
      # internal thread and the block is called back ON the main thread. This
      # is deliberately NOT Ruby Thread.new (the 0.5.0 threads broke Google
      # login and were reverted in 0.6.0; see NetHttpTransport#request).
      #
      # Outside SketchUp (unit tests, plain Ruby) it falls back to the
      # synchronous #get_json and invokes the callback inline — identical
      # contract, so callers never branch.
      #
      # The callback always receives (parsed_hash, nil) on success or
      # (nil, error) on failure — async can't raise usefully. Returns the
      # in-flight request (or nil on the fallback path).
      def get_json_async(path, token: nil, query: nil, &callback)
        raise ArgumentError, "get_json_async requiere un bloque" unless callback

        unless self.class.native_async_available?
          begin
            result = get_json(path, token: token, query: query)
            callback.call(result, nil)
          rescue StandardError => e
            callback.call(nil, e)
          end
          return nil
        end

        request = ::Sketchup::Http::Request.new(url(path, query), ::Sketchup::Http::GET)
        request.headers = headers(token)
        # Un Sketchup::Http::Request sin referencia viva se garbage-collecta
        # antes de completar (gotcha documentado del API) — retener hasta el
        # callback.
        self.class.retain_request(request)
        request.start do |_req, response|
          self.class.release_request(request)
          result, error = parse_async_response(response)
          callback.call(result, error)
        end
        request
      end

      def self.native_async_available?
        defined?(::Sketchup::Http::Request) ? true : false
      end

      def self.retain_request(request)
        (@inflight ||= []) << request
      end

      def self.release_request(request)
        (@inflight ||= []).delete(request)
      end

      def post_json(path, body = {}, token: nil)
        res = @transport.request(
          "POST", url(path),
          headers: headers(token).merge("Content-Type" => "application/json"),
          body: JSON.generate(body)
        )
        parse_json(res)
      end

      # POST with no body (e.g. logout). Returns the raw Response after 2xx check.
      def post_empty(path, token: nil)
        res = @transport.request("POST", url(path), headers: headers(token), body: nil)
        ensure_ok(res)
        res
      end

      def patch_json(path, body = {}, token: nil)
        res = @transport.request(
          "PATCH", url(path),
          headers: headers(token).merge("Content-Type" => "application/json"),
          body: JSON.generate(body)
        )
        parse_json(res)
      end

      # DELETE; returns the raw Response after a 2xx check (204 expected).
      def delete(path, token: nil)
        res = @transport.request("DELETE", url(path), headers: headers(token), body: nil)
        ensure_ok(res)
        res
      end

      # PUT raw bytes (octet-stream), e.g. a component .skp. +extra_headers+ can
      # carry X-Content-SHA256. Returns the parsed JSON response.
      def put_bytes(path, bytes, token: nil, extra_headers: {})
        h = headers(token).merge("Content-Type" => "application/octet-stream").merge(extra_headers)
        res = transport_request("PUT", url(path), headers: h, body: bytes, read_timeout: LONG_READ_TIMEOUT)
        parse_json(res)
      end

      # Downloads a binary body to +dest_path+ (the caller owns the path, e.g. a
      # ".part" temp). Returns the response headers (for X-Content-SHA256).
      def download(path, dest_path, token: nil)
        res = transport_request("GET", url(path), headers: headers(token), body: nil,
                                read_timeout: LONG_READ_TIMEOUT)
        ensure_ok(res)
        File.binwrite(dest_path, res.body.to_s)
        normalize_headers(res.headers)
      end

      private

      # Maps a Sketchup::Http::Response to the same envelope handling the sync
      # path uses (2xx check + JSON parse + ApiError extraction).
      def parse_async_response(response)
        res = Response.new(response.status_code.to_i, {}, response.body)
        [parse_json(res), nil]
      rescue Error => e
        [nil, e]
      rescue StandardError => e
        [nil, Error.new("respuesta async inválida: #{e.message}")]
      end

      def transport_request(method, url, headers:, body:, read_timeout: nil)
        @transport.request(method, url, headers: headers, body: body, read_timeout: read_timeout)
      end

      def url(path, query = nil)
        u = "#{@base_url}#{path}"
        return u if query.nil? || query.empty?

        u + "?" + URI.encode_www_form(query)
      end

      def headers(token)
        h = { "Accept" => "application/json" }
        h["Authorization"] = "Bearer #{token}" if token && !token.to_s.empty?
        h
      end

      def parse_json(res)
        ensure_ok(res)
        body = res.body.to_s
        return {} if body.empty?

        JSON.parse(body)
      rescue JSON::ParserError
        raise Error, "respuesta no es JSON válido"
      end

      def ensure_ok(res)
        return if res.status.to_i.between?(200, 299)

        code, message = error_fields(res)
        raise ApiError.new(res.status.to_i, code, message)
      end

      def error_fields(res)
        parsed = begin
          JSON.parse(res.body.to_s)
        rescue JSON::ParserError, TypeError
          nil
        end
        if parsed.is_a?(Hash) && parsed["error"].is_a?(Hash)
          [parsed["error"]["code"], parsed["error"]["message"]]
        else
          ["http_#{res.status}", "HTTP #{res.status}"]
        end
      end

      def normalize_headers(hdrs)
        return {} unless hdrs.respond_to?(:each)

        hdrs.each_with_object({}) { |(k, v), acc| acc[k.to_s.downcase] = v }
      end
    end

    # Default transport backed by net/http. TLS is verified; on Windows the
    # embedded OpenSSL may lack a default cert store — for the real (https)
    # backend, point SSL_CERT_FILE at a bundled cacert.pem. The mock is http.
    class NetHttpTransport
      # Idle keep-alive window; Supabase closes idle conns well past this.
      KEEP_ALIVE_S = 30

      # Only these are safe to replay after a dead keep-alive connection: a
      # reset can arrive AFTER the server processed the request, and replaying
      # a POST re-executes it (e.g. /v1/auth/refresh would re-send an
      # already-consumed rotating refresh token and force a logout).
      IDEMPOTENT = %w[GET HEAD PUT DELETE].freeze

      # One transport shared by every HttpClient built without an explicit
      # transport/timeouts, so the keep-alive pool survives across UI actions.
      def self.shared
        @shared ||= new
      end

      def initialize(open_timeout: 5, read_timeout: 15)
        @open_timeout = open_timeout
        @read_timeout = read_timeout
        @connections = {}
        @mutex = Mutex.new
      end

      # Reuses one started Net::HTTP per (scheme, host, port) so consecutive
      # requests skip the TCP+TLS handshake. Everything in this codebase runs
      # on SketchUp's main thread (no background Thread.new for network I/O —
      # a prior version's threads caused a real login regression, see
      # ui/callbacks.rb's handle_cloud_login_google comment), so a simple pool
      # is enough. A connection that died while idle surfaces as EOF/reset on
      # the next use — drop it and retry ONCE, idempotent verbs only.
      def request(method, url, headers:, body:, read_timeout: nil)
        uri = URI.parse(url)
        retried = false
        begin
          http = connection(uri)
          http.read_timeout = read_timeout || @read_timeout
          resp = http.request(build_request(method, uri, headers, body))

          hdrs = {}
          resp.each_header { |k, v| hdrs[k] = v }
          HttpClient::Response.new(resp.code.to_i, hdrs, resp.body)
        rescue EOFError, IOError, Errno::ECONNRESET, Errno::ECONNABORTED, Errno::EPIPE
          drop_connection(uri)
          raise if retried || !IDEMPOTENT.include?(method.to_s.upcase)

          retried = true
          retry
        end
      end

      private

      def pool_key(uri)
        [uri.scheme, uri.host, uri.port]
      end

      # The mutex protects only the @connections hash lookup/insert — NEVER the
      # blocking http.start (TCP connect + TLS handshake) below it. Holding the
      # mutex across http.start once caused a real hang: NetHttpTransport.shared
      # is a process-wide singleton, so one slow connect (e.g. an Edge Function
      # cold start) made every other caller queue on this mutex before even
      # starting its own open_timeout, well past the timeout itself.
      def connection(uri)
        key = pool_key(uri)
        http = @mutex.synchronize { @connections[key] }
        return http if http&.started?

        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = (uri.scheme == "https")
        http.open_timeout = @open_timeout
        http.read_timeout = @read_timeout
        http.keep_alive_timeout = KEEP_ALIVE_S
        http.start
        @mutex.synchronize { @connections[key] = http }
        http
      end

      def drop_connection(uri)
        http = @mutex.synchronize { @connections.delete(pool_key(uri)) }
        http.finish if http&.started?
      rescue IOError, StandardError
        nil
      end

      def build_request(method, uri, headers, body)
        klass = case method.to_s.upcase
                when "GET" then Net::HTTP::Get
                when "POST" then Net::HTTP::Post
                when "PUT" then Net::HTTP::Put
                when "PATCH" then Net::HTTP::Patch
                when "DELETE" then Net::HTTP::Delete
                else raise ArgumentError, "método no soportado: #{method}"
                end
        req = klass.new(uri.request_uri)
        headers.each { |k, v| req[k] = v }
        req.body = body if body
        req
      end
    end
  end
end
