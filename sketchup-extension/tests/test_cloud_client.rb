# frozen_string_literal: true

require_relative "test_helper"
require "json"
require "tmpdir"
require_relative File.join(SRC_DIR, "settings", "settings")
require_relative File.join(SRC_DIR, "cloud", "client")

class TestCloudClient < Minitest::Test
  HC = ScanToSketchUp::Cloud::HttpClient
  Client = ScanToSketchUp::Cloud::Client
  S = ScanToSketchUp::Settings

  # Records requests and returns whatever the given proc yields.
  class FakeTransport
    attr_reader :requests

    def initialize(&responder)
      @responder = responder
      @requests = []
    end

    def request(method, url, headers:, body:, read_timeout: nil)
      @requests << { method: method, url: url, headers: headers, body: body, read_timeout: read_timeout }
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
  end

  def resp(status, body, headers = {})
    payload = body.is_a?(String) ? body : JSON.generate(body)
    HC::Response.new(status, headers, payload)
  end

  def client_with(&blk)
    Client.new(http: HC.new("http://mock", transport: FakeTransport.new(&blk)))
  end

  def test_list_scans_sends_bearer_and_parses
    transport = FakeTransport.new do |_m, _u, h, _b|
      assert_equal "Bearer tok", h["Authorization"]
      resp(200, "scans" => [{ "id" => "s1" }, { "id" => "s2" }])
    end
    client = Client.new(http: HC.new("http://mock", transport: transport))
    scans = client.list_scans
    assert_equal %w[s1 s2], scans.map { |s| s["id"] }
    assert_match %r{/v1/scans\z}, transport.requests.last[:url]
  end

  def test_scan_by_id
    client = client_with { |_m, _u, _h, _b| resp(200, "scan" => { "id" => "s9" }) }
    assert_equal "s9", client.scan("s9")["id"]
  end

  def test_download_writes_bytes_and_returns_sha
    Dir.mktmpdir do |dir|
      dest = File.join(dir, "x.part")
      client = client_with do |_m, url, _h, _b|
        assert_match %r{/v1/scans/s1/download\z}, url
        resp(200, "ZIPBYTES", "x-content-sha256" => "abc123")
      end
      sha = client.download_scan("s1", dest)
      assert_equal "abc123", sha
      assert_equal "ZIPBYTES", File.binread(dest)
    end
  end

  def test_api_error_carries_status_and_code
    client = client_with { |_m, _u, _h, _b| resp(401, "error" => { "code" => "unauthorized", "message" => "no" }) }
    err = assert_raises(HC::ApiError) { client.list_scans }
    assert_equal 401, err.status
    assert_equal "unauthorized", err.code
  end

  def test_not_signed_in_raises
    S.clear_cloud_session!
    client = client_with { |_m, _u, _h, _b| resp(200, "scans" => []) }
    assert_raises(ScanToSketchUp::Cloud::Auth::NotSignedInError) { client.list_scans }
  end

  def test_delete_scan_sends_delete_with_bearer
    transport = FakeTransport.new do |m, url, h, _b|
      assert_equal "DELETE", m
      assert_equal "Bearer tok", h["Authorization"]
      assert_match %r{/v1/scans/s1\z}, url
      resp(204, "")
    end
    client = Client.new(http: HC.new("http://mock", transport: transport))
    assert client.delete_scan("s1")
  end

  def test_rename_scan_sends_patch_body
    transport = FakeTransport.new do |m, _u, _h, body|
      assert_equal "PATCH", m
      assert_equal "Renombrado", JSON.parse(body)["projectName"]
      resp(200, "scan" => { "id" => "s1", "project_name" => "Renombrado" })
    end
    client = Client.new(http: HC.new("http://mock", transport: transport))
    assert_equal "s1", client.rename_scan("s1", "Renombrado")["id"]
  end

  # --- folders --------------------------------------------------------------

  def test_list_folders_sends_bearer_and_parses
    transport = FakeTransport.new do |_m, _u, h, _b|
      assert_equal "Bearer tok", h["Authorization"]
      resp(200, "folders" => [{ "id" => "f1" }, { "id" => "f2" }])
    end
    client = Client.new(http: HC.new("http://mock", transport: transport))
    folders = client.list_folders
    assert_equal %w[f1 f2], folders.map { |f| f["id"] }
    assert_match %r{/v1/folders\z}, transport.requests.last[:url]
  end

  def test_create_folder_posts_name
    transport = FakeTransport.new do |m, url, _h, body|
      assert_equal "POST", m
      assert_match %r{/v1/folders\z}, url
      assert_equal "CASA MATEO", JSON.parse(body)["name"]
      resp(201, "folder" => { "id" => "f1", "name" => "CASA MATEO" })
    end
    client = Client.new(http: HC.new("http://mock", transport: transport))
    assert_equal "f1", client.create_folder("CASA MATEO")["id"]
  end

  # position/parent_id omitidos -> NO deben ir en el body (el server los
  # calcula solo cuando la clave está ausente).
  def test_create_folder_omits_position_and_parent_id_by_default
    transport = FakeTransport.new do |_m, _u, _h, body|
      parsed = JSON.parse(body)
      refute parsed.key?("position")
      refute parsed.key?("parentId")
      resp(201, "folder" => { "id" => "f1" })
    end
    client = Client.new(http: HC.new("http://mock", transport: transport))
    client.create_folder("CASA MATEO")
  end

  def test_create_folder_with_position_and_parent_id
    transport = FakeTransport.new do |_m, _u, _h, body|
      parsed = JSON.parse(body)
      assert_equal 2.5, parsed["position"]
      assert_equal "p1", parsed["parentId"]
      resp(201, "folder" => { "id" => "f2" })
    end
    client = Client.new(http: HC.new("http://mock", transport: transport))
    client.create_folder("Sub", position: 2.5, parent_id: "p1")
  end

  def test_update_folder_sends_only_given_keys
    transport = FakeTransport.new do |m, url, _h, body|
      assert_equal "PATCH", m
      assert_match %r{/v1/folders/f1\z}, url
      assert_equal({ "position" => 3 }, JSON.parse(body))
      resp(200, "folder" => { "id" => "f1", "position" => 3 })
    end
    client = Client.new(http: HC.new("http://mock", transport: transport))
    assert_equal 3, client.update_folder("f1", "position" => 3)["position"]
  end

  def test_update_folder_sends_explicit_null_parent_id
    transport = FakeTransport.new do |_m, _u, _h, body|
      parsed = JSON.parse(body)
      assert parsed.key?("parentId")
      assert_nil parsed["parentId"]
      resp(200, "folder" => { "id" => "f1", "parentId" => nil })
    end
    client = Client.new(http: HC.new("http://mock", transport: transport))
    assert_nil client.update_folder("f1", "parentId" => nil)["parentId"]
  end

  def test_delete_folder_sends_delete_with_bearer
    transport = FakeTransport.new do |m, url, h, _b|
      assert_equal "DELETE", m
      assert_equal "Bearer tok", h["Authorization"]
      assert_match %r{/v1/folders/f1\z}, url
      resp(204, "")
    end
    client = Client.new(http: HC.new("http://mock", transport: transport))
    assert client.delete_folder("f1")
  end

  def test_move_scan_sends_patch_with_folder_id
    transport = FakeTransport.new do |m, url, _h, body|
      assert_equal "PATCH", m
      assert_match %r{/v1/scans/s1\z}, url
      assert_equal "f1", JSON.parse(body)["folderId"]
      resp(200, "scan" => { "id" => "s1", "folderId" => "f1" })
    end
    client = Client.new(http: HC.new("http://mock", transport: transport))
    assert_equal "f1", client.move_scan("s1", "f1")["folderId"]
  end

  # nil desasigna: el body debe llevar la clave con `null` literal, no
  # omitirla (CLOUD_API.md §5: ausente = no tocar, null = desasignar).
  def test_move_scan_with_nil_folder_id_sends_json_null
    transport = FakeTransport.new do |_m, _u, _h, body|
      parsed = JSON.parse(body)
      assert parsed.key?("folderId")
      assert_nil parsed["folderId"]
      resp(200, "scan" => { "id" => "s1", "folderId" => nil })
    end
    client = Client.new(http: HC.new("http://mock", transport: transport))
    assert_nil client.move_scan("s1", nil)["folderId"]
  end

  # --- batch (CP-0003) --------------------------------------------------------

  def test_move_scans_batch_sends_scan_ids_and_folder_id
    transport = FakeTransport.new do |m, url, _h, body|
      assert_equal "PATCH", m
      assert_match %r{/v1/scans\z}, url # plural, no /v1/scans/:id
      parsed = JSON.parse(body)
      assert_equal %w[s1 s2], parsed["scanIds"]
      assert_equal "f1", parsed["folderId"]
      resp(200, "updated" => 2)
    end
    client = Client.new(http: HC.new("http://mock", transport: transport))
    assert_equal 2, client.move_scans_batch(%w[s1 s2], "f1")
  end

  def test_move_scans_batch_with_nil_folder_id_sends_json_null
    transport = FakeTransport.new do |_m, _u, _h, body|
      parsed = JSON.parse(body)
      assert parsed.key?("folderId")
      assert_nil parsed["folderId"]
      resp(200, "updated" => 1)
    end
    client = Client.new(http: HC.new("http://mock", transport: transport))
    client.move_scans_batch(%w[s1], nil)
  end

  # --- components ---------------------------------------------------------

  def test_list_components
    client = client_with { |_m, _u, _h, _b| resp(200, "components" => [{ "id" => "c1" }]) }
    assert_equal "c1", client.list_components.first["id"]
  end

  def test_upload_component_posts_metadata
    transport = FakeTransport.new do |m, url, _h, body|
      assert_equal "POST", m
      assert_match %r{/v1/components\z}, url
      assert_equal "c1", JSON.parse(body)["id"]
      resp(201, "component" => { "id" => "c1" })
    end
    client = Client.new(http: HC.new("http://mock", transport: transport))
    assert_equal "c1", client.upload_component("id" => "c1")["id"]
  end

  def test_upload_component_skp_puts_bytes_with_sha
    transport = FakeTransport.new do |m, url, h, body|
      assert_equal "PUT", m
      assert_match %r{/v1/components/c1/skp\z}, url
      assert_equal "abc", h["X-Content-SHA256"]
      assert_equal "BYTES", body
      resp(200, "component" => { "id" => "c1" })
    end
    client = Client.new(http: HC.new("http://mock", transport: transport))
    assert_equal "c1", client.upload_component_skp("c1", "BYTES", "abc")["id"]
  end

  def test_download_component_skp_writes_and_returns_sha
    Dir.mktmpdir do |dir|
      dest = File.join(dir, "c.skp.part")
      client = client_with { |_m, _u, _h, _b| resp(200, "SKP", "x-content-sha256" => "zz") }
      assert_equal "zz", client.download_component_skp("c1", dest)
      assert_equal "SKP", File.binread(dest)
    end
  end

  def test_delete_component
    transport = FakeTransport.new do |m, url, _h, _b|
      assert_equal "DELETE", m
      assert_match %r{/v1/components/c1\z}, url
      resp(204, "")
    end
    client = Client.new(http: HC.new("http://mock", transport: transport))
    assert client.delete_component("c1")
  end
end
