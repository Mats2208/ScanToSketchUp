# frozen_string_literal: true

require "tmpdir"
require_relative "test_helper"
require_relative File.join(SRC_DIR, "settings", "settings")
require_relative File.join(SRC_DIR, "settings", "folder_scanner")

class TestFolderScanner < Minitest::Test
  FS = ScanToSketchUp::Settings::FolderScanner
  S = ScanToSketchUp::Settings

  def setup
    S.store = S::MemoryStore.new
  end

  def teardown
    S.reset_store!
  end

  def test_scans_shared_examples
    entries = FS.scan(SHARED_EXAMPLES)
    names = entries.map(&:name)
    assert_includes names, "sample-wall-corner.scanpkg"
    assert_includes names, "sample-single-wall.scanpkg"
  end

  def test_both_fixtures_are_ready
    entries = FS.scan(SHARED_EXAMPLES)
    entries.each do |e|
      assert_equal :ready, e.status, "#{e.name} should be :ready"
      assert e.size_bytes > 0
      refute e.imported
    end
  end

  def test_imported_flag_reflects_registry
    corner = File.join(SHARED_EXAMPLES, "sample-wall-corner.scanpkg")
    S.record_import(corner, "scan-1", "2026-06-30T00:00:00Z")
    entry = FS.scan(SHARED_EXAMPLES).find { |e| e.name == "sample-wall-corner.scanpkg" }
    assert entry.imported
  end

  def test_missing_folder_returns_empty
    assert_empty FS.scan(nil)
    assert_empty FS.scan("Z:/does/not/exist")
  end

  def test_skip_status_is_fast
    entries = FS.scan(SHARED_EXAMPLES, compute_status: false)
    assert(entries.all? { |e| e.status == :unknown })
  end

  def test_delete_removes_file_sidecar_and_import_record
    Dir.mktmpdir do |dir|
      path = File.join(dir, "x.scanpkg")
      File.write(path, "zip-bytes")
      File.write("#{path}.sha256", "deadbeef  x.scanpkg\n")
      S.record_import(path, "scan-1", "2026-06-30T00:00:00Z")

      FS.delete(path)

      refute File.file?(path)
      refute File.file?("#{path}.sha256")
      refute S.imported?(path)
    end
  end

  def test_delete_missing_file_does_not_raise
    Dir.mktmpdir { |dir| assert FS.delete(File.join(dir, "nope.scanpkg")) }
  end
end
