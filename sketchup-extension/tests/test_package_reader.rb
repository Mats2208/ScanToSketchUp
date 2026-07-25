# frozen_string_literal: true

require "tmpdir"
require "fileutils"
require_relative "test_helper"
require_relative File.join(SRC_DIR, "scanpkg", "package_reader")
require_relative File.join(SRC_DIR, "scanpkg", "cache_manager")
require_relative File.join(SRC_DIR, "commands", "import_scan")

class TestPackageReader < Minitest::Test
  PR = ScanToSketchUp::ScanPkg::PackageReader
  CM = ScanToSketchUp::ScanPkg::CacheManager

  def test_reads_corner_fixture
    pkg = PR.read(Fixtures::CORNER_SCANPKG)
    assert_equal "Sample Wall Corner", pkg.project_name
    assert_equal "0.1.0", pkg.format_version
    assert_equal "11111111-2222-4333-8444-555555555555", pkg.scan_id
    assert_equal 3, pkg.scene.surfaces.length
    assert_equal 2, pkg.scene.objects.length
    assert_empty pkg.warnings
  end

  def test_reads_single_wall_fixture
    pkg = PR.read(Fixtures::SINGLE_SCANPKG)
    assert_equal 2, pkg.scene.surfaces.length
    assert_equal 1, pkg.scene.objects.length
  end

  def test_bundled_demo_fixture_is_present_and_readable
    # The fixture must be bundled INSIDE the extension so it resolves when the
    # extension is installed as an .rbz (repo shared/ folder is not shipped).
    path = ScanToSketchUp::Commands::ImportScan.fixture_path
    assert File.file?(path), "bundled fixture missing at #{path}"
    assert path.include?("fixtures"), "should resolve to the bundled copy, got #{path}"
    assert_equal "Sample Wall Corner", PR.read(path).project_name
  end

  def test_reads_real_corner_fixture
    # Real LiDAR scan: 4 surfaces, 0 objects, verified sidecar.
    pkg = PR.read(Fixtures::REAL_CORNER_SCANPKG)
    assert_equal 4, pkg.scene.surfaces.length
    assert_empty pkg.scene.objects
    assert_equal :ready, PR.status(Fixtures::REAL_CORNER_SCANPKG)
  end

  def test_verifies_sidecar_when_present
    # The committed fixtures ship a .sha256 sidecar; reading through the cache
    # copy (which also copies the sidecar) must pass verification.
    Dir.mktmpdir do |dir|
      cached = CM.copy_to_cache(Fixtures::CORNER_SCANPKG, dir)
      assert File.file?("#{cached}.sha256"), "sidecar should be copied to cache"
      pkg = PR.read(cached)
      assert_equal "Sample Wall Corner", pkg.project_name
    end
  end

  def test_corrupted_sidecar_reports_syncing
    Dir.mktmpdir do |dir|
      cached = CM.copy_to_cache(Fixtures::CORNER_SCANPKG, dir)
      File.write("#{cached}.sha256", "#{'0' * 64}  sample-wall-corner.scanpkg\n")
      err = assert_raises(PR::IncompletePackageError) { PR.read(cached) }
      assert_includes err.message, PR::SYNCING_MESSAGE
    end
  end

  def test_truncated_package_reports_syncing
    Dir.mktmpdir do |dir|
      dest = File.join(dir, "broken.scanpkg")
      File.binwrite(dest, File.binread(Fixtures::CORNER_SCANPKG)[0, 200])
      err = assert_raises(PR::IncompletePackageError) { PR.read(dest) }
      assert_includes err.message, PR::SYNCING_MESSAGE
    end
  end

  def test_empty_file_reports_syncing
    Dir.mktmpdir do |dir|
      dest = File.join(dir, "empty.scanpkg")
      FileUtils.touch(dest)
      assert_raises(PR::IncompletePackageError) { PR.read(dest) }
    end
  end

  def test_wrong_extension_is_invalid
    Dir.mktmpdir do |dir|
      dest = File.join(dir, "notapackage.zip")
      FileUtils.cp(Fixtures::CORNER_SCANPKG, dest)
      assert_raises(PR::InvalidPackageError) { PR.read(dest) }
    end
  end

  def test_missing_file_reports_syncing
    assert_raises(PR::IncompletePackageError) { PR.read("Z:/nope/missing.scanpkg") }
  end

  # The project browser calls .status for every local .scanpkg on every
  # refresh; it must not re-unzip+parse the package when nothing changed.
  def test_status_is_memoized_until_the_file_changes
    PR.clear_status_cache!
    Dir.mktmpdir do |dir|
      dest = File.join(dir, "corner.scanpkg")
      FileUtils.cp(Fixtures::CORNER_SCANPKG, dest)
      original_mtime = File.mtime(dest)
      original_size = File.size(dest)

      assert_equal :ready, PR.status(dest)

      # Corrupt the file's content but pin (mtime, size) back to the exact
      # original values — a non-memoized implementation would ALSO see this
      # corrupted file, so getting :ready back proves the cache is really
      # returning the stale result keyed by (mtime, size), not re-reading.
      corrupted = File.binread(dest)[0, 50].ljust(original_size, "\0")
      File.binwrite(dest, corrupted)
      File.utime(original_mtime, original_mtime, dest)
      assert_equal original_size, File.size(dest)

      assert_equal :ready, PR.status(dest), "stale cache should still report the old, correct status"

      FileUtils.touch(dest, mtime: Time.now + 5)
      refute_equal :ready, PR.status(dest), "mtime change must invalidate the memo"
    end
  ensure
    PR.clear_status_cache!
  end

  def test_status_missing_file_does_not_raise
    PR.clear_status_cache!
    assert_equal :syncing, PR.status("Z:/nope/missing.scanpkg")
  ensure
    PR.clear_status_cache!
  end

  # Only :ready is memoized. A :syncing/:invalid file is, by definition, still
  # changing (e.g. a live Google Drive sync target) — caching a negative
  # result risks wedging the badge forever if a mid-sync write happens to
  # repeat the same (mtime, size). Re-checking a non-ready file is cheap
  # relative to the risk of never recovering automatically.
  def test_status_does_not_cache_syncing_or_invalid
    PR.clear_status_cache!
    Dir.mktmpdir do |dir|
      dest = File.join(dir, "broken.scanpkg")
      File.binwrite(dest, File.binread(Fixtures::CORNER_SCANPKG)[0, 200])
      assert_equal :syncing, PR.status(dest)

      cache = PR.instance_variable_get(:@status_cache)
      refute cache.key?(dest), "a :syncing result must never be written to the cache"
    end
  ensure
    PR.clear_status_cache!
  end

  # The memo survives SketchUp restarts: the first "Escaneos" load of a NEW
  # session must not re-validate (sha256 + unzip + parse) every unchanged
  # local package on the UI thread. Simulate a restart by dropping the
  # in-memory hash and prove the disk cache answers without re-reading.
  def test_status_ready_survives_a_new_session_via_the_disk_cache
    PR.clear_status_cache!
    Dir.mktmpdir do |dir|
      dest = File.join(dir, "corner.scanpkg")
      FileUtils.cp(Fixtures::CORNER_SCANPKG, dest)
      original_mtime = File.mtime(dest)
      original_size = File.size(dest)

      assert_equal :ready, PR.status(dest)
      assert File.file?(PR.status_cache_file), "the :ready memo must be persisted to disk"

      # "New session": in-memory memo gone, disk cache remains. Corrupt the
      # package content (keeping mtime+size) so a re-read would NOT say
      # :ready — getting :ready proves the disk cache answered.
      PR.instance_variable_set(:@status_cache, nil)
      corrupted = File.binread(dest)[0, 50].ljust(original_size, "\0")
      File.binwrite(dest, corrupted)
      File.utime(original_mtime, original_mtime, dest)

      assert_equal :ready, PR.status(dest), "disk cache must answer across sessions without re-reading"
    end
  ensure
    PR.clear_status_cache!
  end

  def test_corrupt_disk_cache_is_ignored
    PR.clear_status_cache!
    FileUtils.mkdir_p(File.dirname(PR.status_cache_file))
    File.write(PR.status_cache_file, "{not json")
    PR.instance_variable_set(:@status_cache, nil)
    assert_equal :ready, PR.status(Fixtures::CORNER_SCANPKG)
  ensure
    PR.clear_status_cache!
  end

  def test_clear_status_cache_removes_the_disk_cache_too
    PR.clear_status_cache!
    assert_equal :ready, PR.status(Fixtures::CORNER_SCANPKG)
    assert File.file?(PR.status_cache_file)
    PR.clear_status_cache!
    refute File.file?(PR.status_cache_file)
  end
end
