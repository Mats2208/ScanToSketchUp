# frozen_string_literal: true

# End-to-end integration test against the real mock server (backend/mock).
# Gated: only runs when RUN_INTEGRATION=1 (needs to spawn a process + bind a
# port + have `webrick` available). Run with: `rake test:integration`.
#
# Exercises the full consumer path with NO SketchUp:
#   login -> list -> download_to_cache -> PackageReader.read -> verify sidecar.

require_relative "../test_helper"
require "socket"
require "net/http"
require "tmpdir"
require_relative File.join(SRC_DIR, "settings", "settings")
require_relative File.join(SRC_DIR, "cloud", "client")
require_relative File.join(SRC_DIR, "cloud", "auth")
require_relative File.join(SRC_DIR, "cloud", "cloud_scanner")
require_relative File.join(SRC_DIR, "cloud", "pkce")
require_relative File.join(SRC_DIR, "cloud", "loopback_server")
require_relative File.join(SRC_DIR, "scanpkg", "cloud_cache_manager")
require_relative File.join(SRC_DIR, "scanpkg", "package_reader")
require_relative File.join(SRC_DIR, "components", "cloud_component_cache")
require_relative File.join(SRC_DIR, "components", "library")
require "digest"

class TestCloudFlowIntegration < Minitest::Test
  Auth = ScanToSketchUp::Cloud::Auth
  Client = ScanToSketchUp::Cloud::Client
  Scanner = ScanToSketchUp::Cloud::CloudScanner
  CCM = ScanToSketchUp::ScanPkg::CloudCacheManager
  Reader = ScanToSketchUp::ScanPkg::PackageReader
  S = ScanToSketchUp::Settings

  SERVER = File.expand_path("../../../backend/mock/server.rb", __dir__)

  def setup
    skip "set RUN_INTEGRATION=1 to run" unless ENV["RUN_INTEGRATION"] == "1"

    @port = free_port
    @data = Dir.mktmpdir("scanmock")
    @pid = spawn(RbConfig.ruby, SERVER, "--port", @port.to_s, "--data", @data, "--seed",
                 out: File::NULL, err: File::NULL)
    wait_for_health
    S.store = S::MemoryStore.new
    S.server_url = "http://127.0.0.1:#{@port}"
  end

  def teardown
    S.reset_store! if defined?(S)
    stop_server
    FileUtils.remove_entry(@data) if @data && File.directory?(@data)
  rescue StandardError
    # best effort
  end

  # Windows' Process.kill("INT") does not reliably terminate the WEBrick child
  # (and then Process.wait hangs), so use a hard KILL there.
  def stop_server
    return unless @pid

    signal = RbConfig::CONFIG["host_os"] =~ /mswin|mingw|cygwin/ ? "KILL" : "INT"
    begin
      Process.kill(signal, @pid)
    rescue StandardError
      nil
    end
    begin
      Process.wait(@pid)
    rescue StandardError
      nil
    end
    @pid = nil
  end

  def test_full_login_list_download_import_path
    Auth.login("demo@scan.local", "demo1234")
    assert S.cloud_signed_in?

    client = Client.new
    entries = Scanner.scan(client)
    assert entries.any?, "el fixture sembrado debe aparecer"
    entry = entries.first
    scan_id = Scanner.scan_id_from_path(entry.path)

    meta = client.scan(scan_id)
    Dir.mktmpdir do |cache|
      path = CCM.download_to_cache(meta, client, cache)
      assert File.file?(path)
      # Downloaded bytes verify against the sidecar and read as a valid package.
      assert_equal :ready, Reader.status(path)
      pkg = Reader.read(path)
      assert_equal "Sample Wall Corner", pkg.project_name
    end
  end

  def test_bad_credentials_rejected
    err = assert_raises(ScanToSketchUp::Cloud::HttpClient::ApiError) do
      Auth.login("demo@scan.local", "wrong")
    end
    assert_equal 401, err.status
  end

  # Full SSO loopback + PKCE loop against the mock's /mock/consent (no real
  # provider, no browser): start -> "open" auth URL -> loopback captures the
  # code -> token exchange -> session persisted. Google and Apple share the flow
  # (only the /v1/auth/<provider>/* path differs); the mock serves both.
  def test_google_sso_loopback_flow
    assert_sso_loopback_flow("google")
  end

  def test_apple_sso_loopback_flow
    assert_sso_loopback_flow("apple")
  end

  def assert_sso_loopback_flow(provider)
    loopback = ScanToSketchUp::Cloud::LoopbackServer.new(port: 0).start
    begin
      pkce = ScanToSketchUp::Cloud::Pkce.generate
      url = Auth.sso_authorization_url(
        provider, redirect_uri: loopback.redirect_uri, challenge: pkce[:challenge], state: pkce[:state]
      )
      follow_redirects(url) # simulates the browser hitting consent -> loopback
      result = loopback.wait(timeout: 10)
      refute_nil result, "el loopback debe capturar el code (#{provider})"
      assert_equal pkce[:state], result[:state]

      session = Auth.complete_sso(
        provider, code: result[:code], verifier: pkce[:verifier], redirect_uri: loopback.redirect_uri
      )
      refute_nil session.access_token
      assert S.cloud_signed_in?
    ensure
      loopback.stop
    end
  end

  def test_rename_and_delete_scan
    Auth.login("demo@scan.local", "demo1234")
    client = Client.new
    id = Scanner.scan_id_from_path(Scanner.scan(client).first.path)

    renamed = client.rename_scan(id, "Nuevo Nombre")
    assert_equal "Nuevo Nombre", renamed["projectName"]
    assert_equal "Nuevo Nombre", client.scan(id)["projectName"]

    assert client.delete_scan(id)
    assert_empty Scanner.scan(client)
    assert_raises(ScanToSketchUp::Cloud::HttpClient::ApiError) { client.delete_scan(id) }
  end

  def test_folders_flow_end_to_end
    Auth.login("demo@scan.local", "demo1234")
    client = Client.new
    scan_id = Scanner.scan_id_from_path(Scanner.scan(client).first.path)

    folder = client.create_folder("CASA MATEO")
    assert_equal "CASA MATEO", folder["name"]
    assert client.list_folders.any? { |f| f["id"] == folder["id"] }

    moved = client.move_scan(scan_id, folder["id"])
    assert_equal folder["id"], moved["folderId"]
    assert_equal folder["id"], client.scan(scan_id)["folderId"]

    renamed = client.update_folder(folder["id"], "name" => "CASA MATEO 2")
    assert_equal "CASA MATEO 2", renamed["name"]

    assert client.delete_folder(folder["id"])
    refute client.list_folders.any? { |f| f["id"] == folder["id"] }
    # DELETE /v1/folders no borra el escaneo -- queda vivo, sin carpeta.
    assert_nil client.scan(scan_id)["folderId"]
  end

  def test_folders_position_parent_and_batch_move_end_to_end
    Auth.login("demo@scan.local", "demo1234")
    client = Client.new
    entries = Scanner.scan(client)
    scan_id_1 = Scanner.scan_id_from_path(entries[0].path)
    scan_id_2 = Scanner.scan_id_from_path(entries[1]&.path || entries[0].path)

    root = client.create_folder("Raíz")
    assert_equal 0, root["scanCount"]
    assert_nil root["parentId"]

    sub = client.create_folder("Sub", parent_id: root["id"])
    assert_equal root["id"], sub["parentId"]

    # position explícito respetado y refleja el nuevo orden en list_folders.
    reordered = client.update_folder(sub["id"], "position" => root["position"] - 1)
    ids_in_order = client.list_folders.map { |f| f["id"] }
    assert ids_in_order.index(reordered["id"]) < ids_in_order.index(root["id"]),
           "sub reordenada antes que root: #{ids_in_order.inspect}"

    # ciclo: mover root para que sea hijo de su propia sub-carpeta -> rechazado.
    assert_raises(ScanToSketchUp::Cloud::HttpClient::ApiError) do
      client.update_folder(root["id"], "parentId" => sub["id"])
    end

    # batch move todo-o-nada.
    updated = client.move_scans_batch([scan_id_1, scan_id_2].uniq, root["id"])
    assert_equal [scan_id_1, scan_id_2].uniq.length, updated
    assert_equal root["id"], client.scan(scan_id_1)["folderId"]

    refreshed_root = client.list_folders.find { |f| f["id"] == root["id"] }
    assert_equal [scan_id_1, scan_id_2].uniq.length, refreshed_root["scanCount"]

    # delete_folder promueve la sub-carpeta a raíz (mismo mecanismo que
    # scans.folder_id on delete set null).
    client.delete_folder(root["id"])
    promoted = client.list_folders.find { |f| f["id"] == sub["id"] }
    assert_nil promoted["parentId"]
  end

  def test_component_upload_sync_and_delete
    Auth.login("demo@scan.local", "demo1234")
    client = Client.new

    client.upload_component(
      "id" => "box_x", "name" => "Box X", "category" => "boxes", "mountType" => "free",
      "widthM" => 0.5, "depthM" => 0.5, "heightM" => 0.5
    )
    skp = "SKP-INTEGRATION-BYTES"
    client.upload_component_skp("box_x", skp, Digest::SHA256.hexdigest(skp))
    assert(client.list_components.any? { |c| c["id"] == "box_x" })

    Dir.mktmpdir do |cache|
      ScanToSketchUp::Components::CloudComponentCache.sync(client, cache)
      idx = File.join(cache, "index.json")
      c = ScanToSketchUp::Components::Library.load(idx).find { |x| x.component_id == "box_x" }
      refute_nil c
      # sync is metadata-only (perf fix: don't freeze SketchUp downloading every
      # .skp up front); the .skp is fetched lazily via ensure_skp on placement.
      refute File.file?(ScanToSketchUp::Components::Library.skp_path(c, idx)),
             "sync no debe bajar el .skp — eso es lazy vía ensure_skp"

      dest = ScanToSketchUp::Components::CloudComponentCache.ensure_skp(client, cache, "box_x")
      assert File.file?(dest)
    end

    assert client.delete_component("box_x")
    refute(client.list_components.any? { |c| c["id"] == "box_x" })
  end

  private

  # GETs +url+ and follows Location redirects (up to 4 hops).
  def follow_redirects(url, hops = 4)
    hops.times do
      res = Net::HTTP.get_response(URI(url))
      return res unless res.is_a?(Net::HTTPRedirection)

      url = res["location"]
    end
    nil
  end

  def free_port
    s = TCPServer.new("127.0.0.1", 0)
    port = s.addr[1]
    s.close
    port
  end

  def wait_for_health
    deadline = Time.now + 15
    loop do
      begin
        Net::HTTP.get_response(URI("http://127.0.0.1:#{@port}/healthz"))
        return
      rescue StandardError
        raise "el mock no arrancó a tiempo" if Time.now > deadline

        sleep 0.2
      end
    end
  end
end
