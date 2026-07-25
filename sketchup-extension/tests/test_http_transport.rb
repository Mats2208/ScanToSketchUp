# frozen_string_literal: true

require_relative "test_helper"
require "json"
require_relative File.join(SRC_DIR, "cloud", "http_client")

class TestHttpTransport < Minitest::Test
  HC = ScanToSketchUp::Cloud::HttpClient

  # Fake that ACCEPTS the read_timeout kwarg and records it.
  class TimeoutAwareTransport
    attr_reader :calls

    def initialize(&responder)
      @responder = responder
      @calls = []
    end

    def request(method, url, headers:, body:, read_timeout: nil)
      @calls << { method: method, url: url, read_timeout: read_timeout }
      @responder.call
    end
  end

  def ok_json
    HC::Response.new(200, {}, JSON.generate({}))
  end

  def test_large_transfers_get_the_long_read_timeout
    t = TimeoutAwareTransport.new { ok_json }
    client = HC.new("http://mock", transport: t)
    client.put_bytes("/v1/components/x/skp", "BYTES")
    client.download("/v1/scans/s1/download", File.join(Dir.tmpdir, "t.part"))
    assert_equal [HC::LONG_READ_TIMEOUT, HC::LONG_READ_TIMEOUT], t.calls.map { |c| c[:read_timeout] }
  end

  def test_plain_json_calls_do_not_override_the_timeout
    t = TimeoutAwareTransport.new { ok_json }
    HC.new("http://mock", transport: t).get_json("/v1/scans")
    assert_nil t.calls.last[:read_timeout]
  end

  # A keep-alive connection that died while idle surfaces as EOF on the next
  # request; the transport must drop it and retry exactly once — and only for
  # idempotent verbs (replaying a POST re-executes it server-side).
  class FlakyHttp
    attr_accessor :read_timeout
    attr_reader :requests

    def initialize(fail_times)
      @fail_times = fail_times
      @requests = 0
    end

    def started? = true
    def finish = nil

    def request(_req)
      @requests += 1
      raise EOFError, "stale keep-alive" if @requests <= @fail_times

      FakeResponse.new
    end
  end

  class FakeResponse
    def code = "200"
    def body = "{}"
    def each_header; end
  end

  def transport_with(http)
    t = ScanToSketchUp::Cloud::NetHttpTransport.new
    t.define_singleton_method(:connection) { |_uri| http }
    t
  end

  def test_dead_keepalive_connection_retries_once
    http = FlakyHttp.new(1)
    res = transport_with(http).request("GET", "http://mock/x", headers: {}, body: nil)
    assert_equal 200, res.status
    assert_equal 2, http.requests
  end

  def test_persistent_failure_is_raised_after_one_retry
    http = FlakyHttp.new(10)
    assert_raises(EOFError) do
      transport_with(http).request("GET", "http://mock/x", headers: {}, body: nil)
    end
    assert_equal 2, http.requests # 1 try + 1 retry, not infinite
  end

  def test_post_is_never_replayed
    http = FlakyHttp.new(1)
    assert_raises(EOFError) do
      transport_with(http).request("POST", "http://mock/refresh", headers: {}, body: "{}")
    end
    assert_equal 1, http.requests # the server may have processed it; do not re-send
  end

  def test_shared_transport_is_a_singleton
    assert_same ScanToSketchUp::Cloud::NetHttpTransport.shared,
                ScanToSketchUp::Cloud::NetHttpTransport.shared
  end

  # Everything in this codebase now runs on the main thread (no background
  # Thread.new for network I/O) — pool_key must not carry Thread.current, or
  # the pool silently stops reusing connections across sequential calls.
  def test_pool_key_is_thread_agnostic
    t = ScanToSketchUp::Cloud::NetHttpTransport.new
    uri = URI.parse("https://mock:443/x")
    assert_equal ["https", "mock", 443], t.send(:pool_key, uri)
  end
end

# --- no backend configured --------------------------------------------------

# This project ships no shared server, so HttpClient can legitimately be handed a
# nil base URL. It must refuse at construction: building "" + "/v1/scans" produces a
# relative URI and net/http dies with "no host given", which sends the user hunting
# for a network problem that does not exist.
class TestHttpClientNotConfigured < Minitest::Test
  HC = ScanToSketchUp::Cloud::HttpClient

  def test_nil_base_url_raises_not_configured
    err = assert_raises(HC::NotConfiguredError) { HC.new(nil) }
    assert_includes err.message, "Configuración"
  end

  def test_empty_and_blank_base_urls_raise
    assert_raises(HC::NotConfiguredError) { HC.new("") }
    assert_raises(HC::NotConfiguredError) { HC.new("   ") }
  end

  # Callers rescue HttpClient::Error broadly; this must be caught by that too.
  def test_is_an_http_client_error
    assert HC::NotConfiguredError < HC::Error
  end

  def test_a_real_url_still_builds
    client = HC.new("https://api.example.com/")
    refute_nil client
  end
end
