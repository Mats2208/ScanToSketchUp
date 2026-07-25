# frozen_string_literal: true

require_relative "test_helper"
require_relative File.join(SRC_DIR, "settings", "settings")
require_relative File.join(SRC_DIR, "cloud", "cloud_scanner")

class TestCloudScanner < Minitest::Test
  Scanner = ScanToSketchUp::Cloud::CloudScanner
  S = ScanToSketchUp::Settings

  # Minimal stand-in for Cloud::Client.
  class FakeClient
    def initialize(scans)
      @scans = scans
    end

    def list_scans
      @scans
    end
  end

  def setup
    S.store = S::MemoryStore.new
  end

  def teardown
    S.reset_store!
  end

  def meta(id, status: "complete", name: nil, folder_id: nil)
    { "id" => id, "projectName" => name, "sizeBytes" => 2048, "status" => status,
      "updatedAt" => "2026-07-01T10:00:00Z", "folderId" => folder_id }
  end

  def test_maps_metadata_to_project_entries
    entries = Scanner.scan(FakeClient.new([meta("abc", name: "Cocina")]))
    e = entries.first
    assert_equal "Cocina", e.name
    assert_equal "cloud:abc", e.path
    assert_equal 2048, e.size_bytes
    assert_equal :ready, e.status
    refute e.imported
    assert_instance_of Time, e.mtime
  end

  def test_status_mapping_draft_is_syncing
    entries = Scanner.scan(FakeClient.new([meta("d1", status: "draft")]))
    assert_equal :syncing, entries.first.status
  end

  def test_name_falls_back_to_id
    entries = Scanner.scan(FakeClient.new([meta("noname", name: nil)]))
    assert_equal "noname", entries.first.name
  end

  def test_imported_flag_keyed_by_scan_id
    S.record_import("/cache/whatever.scanpkg", "abc", "2026-07-01T00:00:00Z")
    entries = Scanner.scan(FakeClient.new([meta("abc")]))
    assert entries.first.imported
  end

  def test_scan_id_from_path
    assert_equal "xyz", Scanner.scan_id_from_path("cloud:xyz")
    assert_nil Scanner.scan_id_from_path("/local/a.scanpkg")
  end

  def test_folder_id_mapped_from_meta
    entries = Scanner.scan(FakeClient.new([meta("f-scan", folder_id: "folder-1")]))
    assert_equal "folder-1", entries.first.folder_id
  end

  def test_folder_id_nil_when_absent
    entries = Scanner.scan(FakeClient.new([meta("no-folder")]))
    assert_nil entries.first.folder_id
  end
end
