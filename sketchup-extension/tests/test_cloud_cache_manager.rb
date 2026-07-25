# frozen_string_literal: true

require_relative "test_helper"
require "digest"
require "tmpdir"
require_relative File.join(SRC_DIR, "scanpkg", "cloud_cache_manager")
require_relative File.join(SRC_DIR, "scanpkg", "package_reader")

class TestCloudCacheManager < Minitest::Test
  CCM = ScanToSketchUp::ScanPkg::CloudCacheManager
  CM = ScanToSketchUp::ScanPkg::CacheManager
  Reader = ScanToSketchUp::ScanPkg::PackageReader

  # A cloud download lands the package IN the cache; ImportScan then calls
  # copy_to_cache on it. Copying a file onto itself must be a safe no-op.
  def test_copy_to_cache_noop_when_already_cached
    Dir.mktmpdir do |cache|
      pkg = File.join(cache, "x.scanpkg")
      File.binwrite(pkg, "ZIPDATA")
      File.write("#{pkg}.sha256", "abc  x.scanpkg")
      dest = CM.copy_to_cache(pkg, cache)
      assert_equal File.expand_path(pkg), File.expand_path(dest)
      assert_equal "ZIPDATA", File.binread(dest)
      assert File.file?("#{dest}.sha256")
    end
  end

  # Stands in for Cloud::Client#download_scan: writes canned bytes to +dest+ and
  # returns the SHA-256 the "server" declares (X-Content-SHA256).
  class FakeClient
    def initialize(bytes, declared_sha)
      @bytes = bytes
      @declared_sha = declared_sha
    end

    def download_scan(_scan_id, dest_path)
      File.binwrite(dest_path, @bytes)
      @declared_sha
    end
  end

  def fixture_bytes
    File.binread(Fixtures::CORNER_SCANPKG)
  end

  def test_download_verifies_and_lands_readable_package
    bytes = fixture_bytes
    sha = Digest::SHA256.hexdigest(bytes)
    meta = { "id" => "s1", "projectName" => "Sample Wall Corner", "sha256" => sha }

    Dir.mktmpdir do |cache|
      path = CCM.download_to_cache(meta, FakeClient.new(bytes, sha), cache)
      assert File.file?(path)
      assert path.end_with?(".scanpkg")
      # Sidecar written in sha256sum format so verify_sidecar runs unchanged.
      sidecar = "#{path}.sha256"
      assert File.file?(sidecar)
      assert_equal "#{sha}  #{File.basename(path)}\n", File.read(sidecar)
      # The whole downstream pipeline reads it as a normal local package.
      assert_equal :ready, Reader.status(path)
    end
  end

  def test_falls_back_to_meta_sha_when_header_absent
    bytes = fixture_bytes
    sha = Digest::SHA256.hexdigest(bytes)
    meta = { "id" => "s1", "projectName" => "X", "sha256" => sha }

    Dir.mktmpdir do |cache|
      # download_scan returns nil (no X-Content-SHA256 header) -> uses meta sha.
      path = CCM.download_to_cache(meta, FakeClient.new(bytes, nil), cache)
      assert File.file?(path)
    end
  end

  def test_checksum_mismatch_raises_and_leaves_no_package
    bytes = fixture_bytes
    wrong = "d" * 64
    meta = { "id" => "s1", "projectName" => "X", "sha256" => nil }

    Dir.mktmpdir do |cache|
      assert_raises(CCM::Error) do
        CCM.download_to_cache(meta, FakeClient.new(bytes, wrong), cache)
      end
      # Neither the final package nor the .part temp should survive.
      assert_empty Dir.glob(File.join(cache, "*.scanpkg"))
      assert_empty Dir.glob(File.join(cache, "*.part"))
    end
  end

  def test_missing_id_raises
    Dir.mktmpdir do |cache|
      assert_raises(CCM::Error) do
        CCM.download_to_cache({ "projectName" => "X" }, FakeClient.new("x", nil), cache)
      end
    end
  end

  # Client that explodes if asked to download — proves the cached path is reused.
  class ExplodingClient
    def download_scan(_id, _dest)
      raise "no debería descargar: ya está en caché"
    end
  end

  def test_reuses_cache_when_sha_matches_without_downloading
    bytes = fixture_bytes
    sha = Digest::SHA256.hexdigest(bytes)
    meta = { "id" => "s1", "sha256" => sha }
    Dir.mktmpdir do |cache|
      # Pre-seed the cache with the exact bytes (as a prior download would).
      File.binwrite(File.join(cache, "s1.scanpkg"), bytes)
      path = CCM.download_to_cache(meta, ExplodingClient.new, cache) # must NOT download
      assert_equal File.join(cache, "s1.scanpkg"), path
      assert File.file?("#{path}.sha256") # sidecar backfilled
    end
  end

  def test_redownloads_when_cached_sha_differs
    Dir.mktmpdir do |cache|
      File.binwrite(File.join(cache, "s1.scanpkg"), "STALE")
      bytes = fixture_bytes
      sha = Digest::SHA256.hexdigest(bytes)
      path = CCM.download_to_cache({ "id" => "s1", "sha256" => sha }, FakeClient.new(bytes, sha), cache)
      assert_equal bytes, File.binread(path) # replaced with fresh download
    end
  end

  def test_cached_predicate
    Dir.mktmpdir do |cache|
      bytes = fixture_bytes
      sha = Digest::SHA256.hexdigest(bytes)
      refute CCM.cached?({ "id" => "s1", "sha256" => sha }, cache)
      File.binwrite(File.join(cache, "s1.scanpkg"), bytes)
      assert CCM.cached?({ "id" => "s1", "sha256" => sha }, cache)
      refute CCM.cached?({ "id" => "s1", "sha256" => "d" * 64 }, cache)
    end
  end

  def test_forget_removes_cached_package_and_sidecar
    Dir.mktmpdir do |cache|
      dest = File.join(cache, "s1.scanpkg")
      File.binwrite(dest, "bytes")
      File.write("#{dest}.sha256", "abc  s1.scanpkg\n")

      CCM.forget("s1", cache)

      refute File.file?(dest)
      refute File.file?("#{dest}.sha256")
    end
  end

  def test_forget_is_a_noop_when_nothing_cached
    Dir.mktmpdir { |cache| CCM.forget("nope", cache) } # must not raise
  end
end
