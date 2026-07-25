# frozen_string_literal: true

require "socket"
require "uri"

module ScanToSketchUp
  module Cloud
    # Tiny loopback HTTP server for the desktop OAuth redirect. The browser (via
    # Supabase) redirects to http://127.0.0.1:<port>/callback?code=...&state=...;
    # this captures the first such hit, shows a success page, and exposes the
    # result. Runs on a background thread so the caller can poll.
    #
    # Uses raw TCPServer (stdlib) — NOT webrick, which is absent from SketchUp's
    # embedded Ruby (3.x dropped it from the default gems). The handler only reads
    # the request line and writes a fixed response — it never touches the SketchUp
    # API, so running it off the main thread is safe.
    class LoopbackServer
      CALLBACK_PATH = "/callback"

      attr_reader :port, :redirect_uri

      # port: fixed port (for a stable Supabase redirect allowlist entry) or 0/nil
      # for an ephemeral port (tests).
      def initialize(port: 0)
        @preferred_port = port || 0
        @mutex = Mutex.new
        @result = nil
      end

      def start
        @server = TCPServer.new("127.0.0.1", @preferred_port)
        @port = @server.addr[1]
        @redirect_uri = "http://127.0.0.1:#{@port}#{CALLBACK_PATH}"
        @thread = Thread.new { serve }
        self
      end

      # The captured result Hash { code:, state:, error: } or nil if none yet.
      def result
        @mutex.synchronize { @result }
      end

      # Blocks until a result arrives or +timeout+ seconds elapse. Returns the
      # result Hash or nil on timeout.
      def wait(timeout: 120, interval: 0.1)
        started = monotonic
        loop do
          r = result
          return r if r
          return nil if monotonic - started > timeout

          sleep interval
        end
      end

      def stop
        @server&.close
        @thread&.join(2)
      rescue StandardError
        nil
      end

      private

      # Accepts connections until the server is closed (favicon, the callback, …).
      def serve
        loop do
          client = @server.accept
          handle_client(client)
        rescue IOError, Errno::EBADF, Errno::ENOTSOCK
          break # server closed via stop
        rescue StandardError
          next
        end
      end

      def handle_client(client)
        request_line = client.gets
        # Drain the rest of the request headers.
        while (line = client.gets) && line != "\r\n"; end
        capture(request_line)
        body = page(@result && @result[:error])
        client.write("HTTP/1.1 200 OK\r\n" \
                     "Content-Type: text/html; charset=utf-8\r\n" \
                     "Content-Length: #{body.bytesize}\r\n" \
                     "Connection: close\r\n\r\n")
        client.write(body)
      rescue StandardError
        nil
      ensure
        begin
          client&.close
        rescue StandardError
          nil
        end
      end

      # Parses "GET /callback?code=..&state=.. HTTP/1.1" and stores the params the
      # first time the callback path is hit (ignores favicon and other requests).
      def capture(request_line)
        return unless request_line

        path = request_line.split(" ")[1].to_s
        return unless path.start_with?(CALLBACK_PATH)

        query = path.include?("?") ? path.split("?", 2)[1].to_s : ""
        params = begin
          URI.decode_www_form(query).to_h
        rescue StandardError
          {}
        end
        @mutex.synchronize do
          @result ||= { code: params["code"], state: params["state"], error: params["error"] }
        end
      end

      def page(error)
        message = error ? "No se pudo iniciar sesión: #{error}" : "Sesión iniciada. Podés volver a SketchUp."
        <<~HTML
          <!DOCTYPE html><html lang="es"><head><meta charset="utf-8">
          <title>Scan To SketchUp</title>
          <style>body{font-family:system-ui,sans-serif;background:#111;color:#eee;display:flex;
          min-height:100vh;align-items:center;justify-content:center;margin:0}
          .card{padding:32px 40px;background:#1b1b1b;border-radius:12px;text-align:center}</style>
          </head><body><div class="card"><h2>Scan To SketchUp</h2><p>#{message}</p></div></body></html>
        HTML
      end

      def monotonic
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      rescue StandardError
        Time.now.to_f
      end
    end
  end
end
