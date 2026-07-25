# frozen_string_literal: true

require_relative "test_helper"
require "json"
require_relative File.join(SRC_DIR, "settings", "settings")
require_relative File.join(SRC_DIR, "cloud", "client")
require_relative File.join(SRC_DIR, "ui", "callbacks")

# BLG-17: async GETs. Outside SketchUp there is no Sketchup::Http, so
# get_json_async falls back to the synchronous transport and invokes the
# callback inline — these tests exercise that contract (same envelope, error
# as value) plus the deferred-response protocol of the dialog bridge.
class TestCloudAsync < Minitest::Test
  HC = ScanToSketchUp::Cloud::HttpClient
  Client = ScanToSketchUp::Cloud::Client
  CB = ScanToSketchUp::UI::Callbacks
  S = ScanToSketchUp::Settings

  class FakeTransport
    def initialize(&responder)
      @responder = responder
    end

    def request(method, url, headers:, body:, read_timeout: nil)
      @responder.call(method, url, headers, body)
    end
  end

  def setup
    S.store = S::MemoryStore.new
    S.cloud_session = {
      "access_token" => "tok", "refresh_token" => "ref",
      "expires_at" => (Time.now + 3600).utc.iso8601, "email" => "e@x.com", "user_id" => "u1"
    }
  end

  def teardown
    S.reset_store!
    CB.cloud_client_override = nil
  end

  def resp(status, body)
    HC::Response.new(status, {}, JSON.generate(body))
  end

  # --- HttpClient#get_json_async (fallback path) ---------------------------

  def test_get_json_async_fallback_delivers_parsed_body
    http = HC.new("http://mock", transport: FakeTransport.new { |_m, _u, _h, _b| resp(200, "scans" => []) })
    called = nil
    http.get_json_async("/v1/scans", token: "tok") { |data, err| called = [data, err] }
    refute_nil called, "callback must run inline on the fallback path"
    assert_equal({ "scans" => [] }, called[0])
    assert_nil called[1]
  end

  def test_get_json_async_fallback_delivers_api_error_as_value
    http = HC.new(
      "http://mock",
      transport: FakeTransport.new { |_m, _u, _h, _b| resp(401, "error" => { "code" => "unauthorized", "message" => "no" }) }
    )
    called = nil
    http.get_json_async("/v1/scans", token: "tok") { |data, err| called = [data, err] }
    assert_nil called[0]
    assert_instance_of HC::ApiError, called[1]
    assert_equal 401, called[1].status
  end

  def test_get_json_async_requires_a_block
    http = HC.new("http://mock", transport: FakeTransport.new { |_m, _u, _h, _b| resp(200, {}) })
    assert_raises(ArgumentError) { http.get_json_async("/v1/scans") }
  end

  # --- Client async wrappers -------------------------------------------------

  def client_with(&blk)
    Client.new(http: HC.new("http://mock", transport: FakeTransport.new(&blk)))
  end

  def test_list_scans_async_unwraps_the_scans_array
    client = client_with { |_m, u, h, _b|
      assert_match %r{/v1/scans\z}, u
      assert_equal "Bearer tok", h["Authorization"]
      resp(200, "scans" => [{ "id" => "s1" }])
    }
    got = nil
    client.list_scans_async { |scans, err| got = [scans, err] }
    assert_equal %w[s1], got[0].map { |s| s["id"] }
    assert_nil got[1]
  end

  def test_list_folders_async_unwraps_and_passes_errors
    client = client_with { |_m, _u, _h, _b| resp(500, "error" => { "code" => "boom", "message" => "x" }) }
    got = nil
    client.list_folders_async { |folders, err| got = [folders, err] }
    assert_nil got[0]
    assert_instance_of HC::ApiError, got[1]
  end

  def test_list_components_async_unwraps_the_components_array
    client = client_with { |_m, u, _h, _b|
      assert_match %r{/v1/components\z}, u
      resp(200, "components" => [{ "id" => "c1" }])
    }
    got = nil
    client.list_components_async { |components, err| got = [components, err] }
    assert_equal %w[c1], got[0].map { |c| c["id"] }
    assert_nil got[1]
  end

  def test_async_wrappers_raise_not_signed_in_synchronously
    S.cloud_session = nil
    client = client_with { |_m, _u, _h, _b| flunk "no request without a session" }
    assert_raises(ScanToSketchUp::Cloud::Auth::NotSignedInError) do
      client.list_scans_async { |_s, _e| flunk "callback must not run" }
    end
  end

  # --- Callbacks deferred protocol -------------------------------------------

  def scan_meta
    { "id" => "abc", "projectName" => "Cocina", "sizeBytes" => 2048,
      "status" => "complete", "updatedAt" => "2026-07-01T10:00:00Z" }
  end

  def test_dispatch_with_responder_defers_cloud_list_scans
    stub = Object.new
    meta = scan_meta
    stub.define_singleton_method(:list_scans_async) { |&blk| blk.call([meta], nil) }
    CB.cloud_client_override = stub

    responses = []
    result = CB.dispatch("cloud_list_scans", {}, ->(r) { responses << r })
    assert result.equal?(CB::DEFERRED), "handler must defer when a responder is given"
    assert_equal 1, responses.length
    assert responses[0]["ok"], responses[0]["error"].to_s
    assert_equal "Cocina", responses[0]["scans"][0]["name"]
  end

  def test_dispatch_with_responder_maps_async_errors_to_error_response
    stub = Object.new
    stub.define_singleton_method(:list_scans_async) do |&blk|
      blk.call(nil, HC::ApiError.new(500, "boom", "se rompió"))
    end
    CB.cloud_client_override = stub

    responses = []
    result = CB.dispatch("cloud_list_scans", {}, ->(r) { responses << r })
    assert result.equal?(CB::DEFERRED)
    refute responses[0]["ok"]
    assert_match(/boom/, responses[0]["error"])
  end

  def test_dispatch_with_responder_defers_cloud_list_folders
    stub = Object.new
    stub.define_singleton_method(:list_folders_async) do |&blk|
      blk.call([{ "id" => "f1", "name" => "Casa", "scanCount" => 2, "position" => 1, "parentId" => nil }], nil)
    end
    CB.cloud_client_override = stub

    responses = []
    result = CB.dispatch("cloud_list_folders", {}, ->(r) { responses << r })
    assert result.equal?(CB::DEFERRED)
    assert responses[0]["ok"], responses[0]["error"].to_s
    assert_equal "Casa", responses[0]["folders"][0]["name"]
  end

  def test_dispatch_without_responder_keeps_the_sync_path
    stub = Object.new
    meta = scan_meta
    stub.define_singleton_method(:list_scans) { [meta] }
    stub.define_singleton_method(:list_scans_async) { |&_blk| flunk "sync path must not call async" }
    CB.cloud_client_override = stub

    res = CB.dispatch("cloud_list_scans", {})
    assert res["ok"], res["error"].to_s
    assert_equal "Cocina", res["scans"][0]["name"]
  end

  def test_sync_not_signed_in_still_resolves_inline_even_with_responder
    # access_token! raises BEFORE any async work: with_cloud_errors catches it
    # and the dispatch returns the error inline (not DEFERRED) — the dialog
    # resolves once, immediately.
    stub = Object.new
    stub.define_singleton_method(:list_scans_async) do |&_blk|
      raise ScanToSketchUp::Cloud::Auth::NotSignedInError, "iniciá sesión"
    end
    CB.cloud_client_override = stub

    responses = []
    result = CB.dispatch("cloud_list_scans", {}, ->(r) { responses << r })
    refute result.equal?(CB::DEFERRED)
    refute result["ok"]
    assert_empty responses, "the responder must not fire when the handler resolved inline"
  end
end
