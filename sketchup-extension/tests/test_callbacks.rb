# frozen_string_literal: true

require_relative "test_helper"
require_relative File.join(SRC_DIR, "settings", "settings")
require_relative File.join(SRC_DIR, "ui", "callbacks")

class TestCallbacks < Minitest::Test
  CB = ScanToSketchUp::UI::Callbacks
  S = ScanToSketchUp::Settings

  def setup
    S.store = S::MemoryStore.new
  end

  def teardown
    S.reset_store!
    CB.cloud_client_override = nil
  end

  # --- no backend configured -----------------------------------------------

  def test_cloud_status_reports_unconfigured_on_a_fresh_install
    res = CB.dispatch("cloud_status", {})
    assert res["ok"]
    refute res["configured"], "a fresh install has no backend"
    assert_nil res["serverUrl"]
  end

  def test_cloud_status_reports_configured_once_a_server_is_set
    S.server_url = "https://api.example.com"
    res = CB.dispatch("cloud_status", {})
    assert res["configured"]
    assert_equal "https://api.example.com", res["serverUrl"]
  end

  # Guards against a stale session making an unconfigured install look signed in.
  def test_never_signed_in_without_a_backend
    S.cloud_session = { "email" => "a@b.c", "access_token" => "t" }
    res = CB.dispatch("cloud_status", {})
    refute res["configured"]
    refute res["signedIn"], "cannot be signed in with no backend to be signed in to"
  end

  def test_setting_a_server_makes_the_install_configured
    res = CB.dispatch("cloud_set_server", { "serverUrl" => "https://api.example.com" })
    assert res["ok"]
    assert res["configured"]
    assert_equal "https://api.example.com", S.server_url
  end

  def test_unknown_action_rejected
    ok, errors = CB.validate("drop_database", {})
    refute ok
    assert(errors.first.include?("desconocida"))
  end

  def test_missing_required_param
    ok, errors = CB.validate("import_package", {})
    refute ok
    assert(errors.any? { |e| e.include?("path") })
  end

  def test_valid_action_passes
    ok, = CB.validate("import_package", { "path" => "x.scanpkg" })
    assert ok
  end

  def test_dispatch_unknown_returns_error_response
    res = CB.dispatch("nope", {})
    refute res["ok"]
    assert res["error"]
  end

  def test_dispatch_list_projects_is_pure
    res = CB.dispatch("list_projects", { "folder" => SHARED_EXAMPLES })
    assert res["ok"]
    assert_equal SHARED_EXAMPLES, res["folder"]
    assert res["projects"].length >= 2
    project = res["projects"].find { |p| p["name"] == "sample-wall-corner.scanpkg" }
    assert_equal "ready", project["status"]
    assert project["sizeHuman"]
  end

  def test_dispatch_get_settings
    res = CB.dispatch("get_settings", {})
    assert res["ok"]
    assert_equal "m", res["settings"]["display_units"]
  end

  def test_dispatch_update_settings_validates
    res = CB.dispatch("update_settings", { "display_units" => "cm", "dimension_tolerance_m" => 0.02 })
    assert res["ok"]
    assert_equal "cm", S.display_units
  end

  def test_dispatch_preview_package
    res = CB.dispatch("preview_package", { "path" => Fixtures::CORNER_SCANPKG })
    assert res["ok"]
    assert_equal "Sample Wall Corner", res["preview"]["projectName"]
    assert_equal 3, res["preview"]["surfaces"].length
    assert_equal 2, res["preview"]["objects"].length
  end

  # --- cloud actions --------------------------------------------------------

  def test_cloud_actions_are_whitelisted
    %w[cloud_status cloud_set_server cloud_login cloud_logout cloud_login_google
       cloud_google_poll cloud_list_scans cloud_preview_scan cloud_import_scan].each do |action|
      assert CB::ACTIONS.key?(action), "falta la acción #{action}"
    end
  end

  def test_cloud_google_poll_without_flow_is_not_pending
    res = CB.dispatch("cloud_google_poll", {})
    assert res["ok"]
    refute res["pending"]
  end

  def test_cloud_login_requires_email_and_password
    ok, errors = CB.validate("cloud_login", { "email" => "e@x.com" })
    refute ok
    assert(errors.any? { |e| e.include?("password") })
  end

  def test_cloud_import_requires_scan_id
    ok, errors = CB.validate("cloud_import_scan", {})
    refute ok
    assert(errors.any? { |e| e.include?("scanId") })
  end

  def test_list_components_tags_source_per_item
    # Signed out -> only the local/bundled library, every item tagged "local".
    res = CB.dispatch("list_components", {})
    assert res["ok"]
    assert res["components"].is_a?(Array)
    assert(res["components"].all? { |c| c["source"] == "local" }) unless res["components"].empty?
  end

  def test_normalize_destination
    assert_equal :cloud, CB.send(:normalize_destination, "cloud")
    assert_equal :local, CB.send(:normalize_destination, "local")
    # blank -> depends on session; signed out -> local
    assert_equal :local, CB.send(:normalize_destination, "")
  end

  def test_dispatch_cloud_status_reports_state
    res = CB.dispatch("cloud_status", {})
    assert res["ok"]
    assert_nil res["serverUrl"] # nothing configured in this fixture
    refute res["configured"]
    refute res["signedIn"]
  end

  def test_dispatch_cloud_set_server_validates
    res = CB.dispatch("cloud_set_server", { "serverUrl" => "https://api.example.com" })
    assert res["ok"]
    assert_equal "https://api.example.com", S.server_url
    bad = CB.dispatch("cloud_set_server", { "serverUrl" => "ftp://nope" })
    refute bad["ok"]
  end

  def test_add_selection_actions_are_whitelisted
    assert CB::ACTIONS.key?("add_selection_to_library")
    assert CB::ACTIONS.key?("add_selection_as_assembly")
  end

  # Deleting a cloud component must NOT re-sync the whole library (that
  # re-downloaded every .skp and froze SketchUp); it removes locally.
  def test_delete_component_removes_locally_without_full_resync
    require "fileutils"
    ccc = ScanToSketchUp::Components::CloudComponentCache
    Dir.mktmpdir do |base|
      old = ENV["LOCALAPPDATA"]
      begin
        ENV["LOCALAPPDATA"] = base
        S.cloud_session = { "user_id" => "u-test", "access_token" => "t", "email" => "e@x.com" }

        dir = ccc.current_cache_dir(S)
        FileUtils.mkdir_p(dir)
        ccc.write_index(dir, [
                          { "componentId" => "a", "name" => "A", "category" => "equipos",
                            "mountType" => "free", "widthM" => 1, "depthM" => 1, "heightM" => 1,
                            "primitive" => { "shape" => "box" } }
                        ])

        stub = Object.new
        def stub.delete_component(_id) = true
        def stub.list_components = raise("delete must not trigger a full re-sync")
        def stub.download_component_skp(*) = raise("delete must not download")
        CB.cloud_client_override = stub

        res = CB.dispatch("delete_component", { "componentId" => "a" })
        assert res["ok"], res["error"].to_s
        assert_nil ccc.index_entry(dir, "a")
      ensure
        ENV["LOCALAPPDATA"] = old
      end
    end
  end

  def test_delete_local_component_is_whitelisted
    assert CB::ACTIONS.key?("delete_local_component")
  end

  # Without a user-writable library yet, effective_index_path resolves to the
  # bundled read-only demo index — deleting must refuse, not corrupt it.
  def test_delete_local_component_refuses_the_bundled_index
    old = ENV["APPDATA"]
    begin
      ENV["APPDATA"] = Dir.mktmpdir # no user index.json here -> resolves to the demo
      res = CB.dispatch("delete_local_component", { "componentId" => "anything" })
      refute res["ok"]
    ensure
      ENV["APPDATA"] = old
    end
  end

  def test_delete_local_component_removes_from_user_library
    old = ENV["APPDATA"]
    begin
      ENV["APPDATA"] = Dir.mktmpdir
      dir = File.join(ENV["APPDATA"], "ScanToSketchUp", "components")
      FileUtils.mkdir_p(dir)
      File.write(File.join(dir, "index.json"), JSON.generate("components" => [
                    { "componentId" => "a", "name" => "A", "category" => "equipos",
                      "mountType" => "free", "widthM" => 1, "depthM" => 1, "heightM" => 1,
                      "primitive" => { "shape" => "box" } }
                  ]))

      res = CB.dispatch("delete_local_component", { "componentId" => "a" })
      assert res["ok"], res["error"].to_s
      refute (res["components"] || []).any? { |c| c["componentId"] == "a" }
    ensure
      ENV["APPDATA"] = old
    end
  end

  def test_delete_scan_requires_scan_id_or_path
    res = CB.dispatch("delete_scan", {})
    refute res["ok"]
  end

  def test_delete_scan_cloud_tolerates_404
    stub = Object.new
    def stub.delete_scan(_id) = raise ScanToSketchUp::Cloud::HttpClient::ApiError.new(404, "not_found", "x")
    CB.cloud_client_override = stub
    S.cloud_session = { "user_id" => "u", "access_token" => "t", "email" => "e@x.com" }
    res = CB.dispatch("delete_scan", { "scanId" => "s1" })
    assert res["ok"], res["error"].to_s
  end

  def test_delete_scan_local_deletes_file_and_import_record
    Dir.mktmpdir do |dir|
      path = File.join(dir, "x.scanpkg")
      File.write(path, "bytes")
      S.record_import(path, "scan-1", "2026-06-30T00:00:00Z")
      res = CB.dispatch("delete_scan", { "path" => path })
      assert res["ok"], res["error"].to_s
      refute File.file?(path)
      refute S.imported?(path)
    end
  end

  def test_dispatch_cloud_list_scans_uses_injected_client
    stub = Object.new
    def stub.list_scans
      [{ "id" => "abc", "projectName" => "Cocina", "sizeBytes" => 2048,
         "status" => "complete", "updatedAt" => "2026-07-01T10:00:00Z" }]
    end
    CB.cloud_client_override = stub
    res = CB.dispatch("cloud_list_scans", {})
    assert res["ok"]
    scan = res["scans"].first
    assert_equal "abc", scan["scanId"]
    assert_equal "cloud", scan["source"]
    assert_equal "ready", scan["status"]
  ensure
    CB.cloud_client_override = nil
  end

  def test_cloud_project_hash_includes_folder_id
    stub = Object.new
    def stub.list_scans
      [{ "id" => "abc", "projectName" => "Cocina", "sizeBytes" => 2048,
         "status" => "complete", "updatedAt" => "2026-07-01T10:00:00Z", "folderId" => "f1" }]
    end
    CB.cloud_client_override = stub
    res = CB.dispatch("cloud_list_scans", {})
    assert res["ok"]
    assert_equal "f1", res["scans"].first["folderId"]
  ensure
    CB.cloud_client_override = nil
  end

  # --- folders --------------------------------------------------------------

  def test_cloud_folder_actions_are_whitelisted
    %w[cloud_list_folders cloud_create_folder cloud_update_folder cloud_delete_folder
       cloud_move_scan cloud_move_scans].each do |a|
      assert CB::ACTIONS.key?(a), "falta la acción #{a}"
    end
  end

  def test_cloud_create_folder_requires_name
    ok, errors = CB.validate("cloud_create_folder", {})
    refute ok
    assert(errors.any? { |e| e.include?("name") })
  end

  # Punto crítico del diseño: "mover a Sin Carpeta" manda folderId="" a
  # propósito, así que NO puede estar en la whitelist de requeridos (el
  # validador genérico rechazaría cualquier requerido vacío).
  def test_cloud_move_scan_does_not_require_folder_id
    ok, = CB.validate("cloud_move_scan", { "scanId" => "s1" })
    assert ok
  end

  # CP-0003: cloud_update_folder solo exige folderId -- name/position/
  # parentId son opcionales/independientes.
  def test_cloud_update_folder_only_requires_folder_id
    ok, = CB.validate("cloud_update_folder", { "folderId" => "f1" })
    assert ok
  end

  # scanIds vacío ([]) no debe fallar la validación genérica (el todo-o-nada
  # de un array vacío es responsabilidad del server).
  def test_cloud_move_scans_only_requires_scan_ids_key
    ok, = CB.validate("cloud_move_scans", { "scanIds" => [] })
    assert ok
  end

  def test_dispatch_cloud_list_folders_uses_injected_client
    stub = Object.new
    def stub.list_folders
      [{ "id" => "f1", "name" => "CASA MATEO", "createdAt" => "2026-07-02T00:00:00Z",
         "updatedAt" => "2026-07-02T00:00:00Z", "position" => 1, "parentId" => nil, "scanCount" => 3 }]
    end
    CB.cloud_client_override = stub
    res = CB.dispatch("cloud_list_folders", {})
    assert res["ok"]
    f = res["folders"].first
    assert_equal "CASA MATEO", f["name"]
    assert_equal 1, f["position"]
    assert_nil f["parentId"]
    assert_equal 3, f["scanCount"]
  ensure
    CB.cloud_client_override = nil
  end

  def test_dispatch_cloud_create_folder
    stub = Object.new
    def stub.create_folder(name, position:, parent_id:) = { "id" => "f1", "name" => name }
    CB.cloud_client_override = stub
    res = CB.dispatch("cloud_create_folder", { "name" => "CASA MATEO" })
    assert res["ok"]
    assert_equal "CASA MATEO", res["folder"]["name"]
  ensure
    CB.cloud_client_override = nil
  end

  def test_dispatch_cloud_create_folder_passes_position_and_parent_id
    stub = Object.new
    def stub.create_folder(name, position:, parent_id:)
      { "id" => "f2", "name" => name, "position" => position, "parentId" => parent_id }
    end
    CB.cloud_client_override = stub
    res = CB.dispatch("cloud_create_folder", { "name" => "Sub", "position" => 2, "parentId" => "p1" })
    assert res["ok"]
    assert_equal 2, res["folder"]["position"]
    assert_equal "p1", res["folder"]["parentId"]
  ensure
    CB.cloud_client_override = nil
  end

  def test_dispatch_cloud_update_folder_sends_only_present_keys
    stub = Object.new
    def stub.update_folder(id, updates) = { "id" => id }.merge(updates)
    CB.cloud_client_override = stub
    res = CB.dispatch("cloud_update_folder", { "folderId" => "f1", "position" => 5 })
    assert res["ok"]
    assert_equal 5, res["folder"]["position"]
    # folder_hash serializa una forma fija -- lo que importa acá es que el
    # cliente NO haya mandado "name" en updates (el stub solo devuelve lo
    # que recibió), no que la respuesta serializada omita la clave.
    assert_nil res["folder"]["name"]
  ensure
    CB.cloud_client_override = nil
  end

  def test_dispatch_cloud_update_folder_parent_id_empty_string_means_root
    stub = Object.new
    def stub.update_folder(id, updates) = { "id" => id }.merge(updates)
    CB.cloud_client_override = stub
    res = CB.dispatch("cloud_update_folder", { "folderId" => "f1", "parentId" => "" })
    assert res["ok"]
    assert_nil res["folder"]["parentId"]
  ensure
    CB.cloud_client_override = nil
  end

  def test_dispatch_cloud_update_folder_rejects_empty_updates
    res = CB.dispatch("cloud_update_folder", { "folderId" => "f1" })
    refute res["ok"]
    assert_match(/nada para actualizar/, res["error"])
  end

  def test_dispatch_cloud_delete_folder_tolerates_404
    stub = Object.new
    def stub.delete_folder(_id) = raise ScanToSketchUp::Cloud::HttpClient::ApiError.new(404, "not_found", "x")
    CB.cloud_client_override = stub
    res = CB.dispatch("cloud_delete_folder", { "folderId" => "f1" })
    assert res["ok"], res["error"].to_s
  ensure
    CB.cloud_client_override = nil
  end

  def test_dispatch_cloud_move_scan_assigns_folder
    stub = Object.new
    def stub.move_scan(scan_id, folder_id) = { "id" => scan_id, "folderId" => folder_id }
    CB.cloud_client_override = stub
    res = CB.dispatch("cloud_move_scan", { "scanId" => "s1", "folderId" => "f1" })
    assert res["ok"]
    assert_equal "f1", res["folderId"]
  ensure
    CB.cloud_client_override = nil
  end

  def test_dispatch_cloud_move_scan_empty_folder_id_unassigns
    stub = Object.new
    def stub.move_scan(scan_id, folder_id) = { "id" => scan_id, "folderId" => folder_id }
    CB.cloud_client_override = stub
    res = CB.dispatch("cloud_move_scan", { "scanId" => "s1", "folderId" => "" })
    assert res["ok"]
    assert_nil res["folderId"]
  ensure
    CB.cloud_client_override = nil
  end

  def test_dispatch_cloud_move_scans_batch
    stub = Object.new
    def stub.move_scans_batch(scan_ids, _folder_id) = scan_ids.size
    CB.cloud_client_override = stub
    res = CB.dispatch("cloud_move_scans", { "scanIds" => %w[s1 s2 s3], "folderId" => "f1" })
    assert res["ok"]
    assert_equal 3, res["updated"]
    assert_equal "f1", res["folderId"]
  ensure
    CB.cloud_client_override = nil
  end

  def test_dispatch_cloud_move_scans_empty_folder_id_unassigns
    stub = Object.new
    def stub.move_scans_batch(_scan_ids, folder_id) = (folder_id.nil? ? 2 : 0)
    CB.cloud_client_override = stub
    res = CB.dispatch("cloud_move_scans", { "scanIds" => %w[s1 s2], "folderId" => "" })
    assert res["ok"]
    assert_nil res["folderId"]
    assert_equal 2, res["updated"]
  ensure
    CB.cloud_client_override = nil
  end
end
