# frozen_string_literal: true

require_relative "test_helper"
require "digest"
require "base64"
require "tmpdir"
require "fileutils"
require_relative File.join(SRC_DIR, "components", "cloud_component_cache")
require_relative File.join(SRC_DIR, "components", "library")

class TestCloudComponentCache < Minitest::Test
  CCC = ScanToSketchUp::Components::CloudComponentCache
  Library = ScanToSketchUp::Components::Library

  # Stands in for Cloud::Client: returns given components; writes canned .skp
  # bytes and counts downloads (sync must never trigger one).
  class FakeClient
    attr_reader :downloads

    def initialize(components, skp_bytes: nil, skp_sha: nil)
      @components = components
      @skp_bytes = skp_bytes
      @skp_sha = skp_sha
      @downloads = 0
    end

    def list_components
      @components
    end

    def download_component_skp(_id, dest)
      @downloads += 1
      File.binwrite(dest, @skp_bytes)
      @skp_sha
    end
  end

  def png_data_uri
    "data:image/png;base64,#{Base64.strict_encode64("PNGDATA")}"
  end

  def index(dir)
    File.join(dir, "index.json")
  end

  def tank(sha)
    {
      "id" => "tank_a", "name" => "Tank A", "category" => "tanks", "mountType" => "floor",
      "widthM" => 0.7, "depthM" => 0.7, "heightM" => 1.8, "originConvention" => "bottom-center",
      "thumb" => png_data_uri, "hasSkp" => true, "sha256" => sha
    }
  end

  def test_sync_is_metadata_only_but_Library_reads_it
    skp = "SKPBYTES"
    sha = Digest::SHA256.hexdigest(skp)
    client = FakeClient.new([tank(sha)], skp_bytes: skp, skp_sha: sha)
    Dir.mktmpdir do |dir|
      CCC.sync(client, dir)

      assert File.file?(index(dir))
      assert File.file?(File.join(dir, "thumbs", "tank_a.png"))
      # metadata-only: the .skp is NOT downloaded during sync
      refute File.file?(File.join(dir, "tanks", "tank_a.skp"))
      assert_equal 0, client.downloads

      entry = CCC.index_entry(dir, "tank_a")
      assert_equal "tanks/tank_a.skp", entry["file"]
      assert_equal sha, entry["skpSha256"]

      c = Library.load(index(dir)).first
      assert_equal "tank_a", c.component_id
      assert_equal "floor", c.mount_type
      refute_nil Library.thumb_data_uri(c, index(dir))
    end
  end

  def test_ensure_skp_downloads_once_then_uses_cache
    skp = "SKPBYTES"
    sha = Digest::SHA256.hexdigest(skp)
    client = FakeClient.new([tank(sha)], skp_bytes: skp, skp_sha: sha)
    Dir.mktmpdir do |dir|
      CCC.sync(client, dir)

      dest = CCC.ensure_skp(client, dir, "tank_a")
      assert_equal 1, client.downloads
      assert_equal "SKPBYTES", File.binread(dest)
      assert File.file?("#{dest}.sha256")

      # second call: sidecar matches -> no network, no re-hash of the file
      assert_equal dest, CCC.ensure_skp(client, dir, "tank_a")
      assert_equal 1, client.downloads
    end
  end

  # A cache populated by the old eager sync has .skp files but no sidecars:
  # hash the existing file once instead of re-downloading the whole library.
  def test_ensure_skp_hashes_existing_file_when_sidecar_is_missing
    skp = "SKPBYTES"
    sha = Digest::SHA256.hexdigest(skp)
    client = FakeClient.new([tank(sha)], skp_bytes: skp, skp_sha: sha)
    Dir.mktmpdir do |dir|
      CCC.sync(client, dir)
      dest = File.join(dir, "tanks", "tank_a.skp")
      FileUtils.mkdir_p(File.dirname(dest))
      File.binwrite(dest, skp) # pre-existing valid file, no sidecar

      assert_equal dest, CCC.ensure_skp(client, dir, "tank_a")
      assert_equal 0, client.downloads
      assert File.file?("#{dest}.sha256") # sidecar backfilled for next time
    end
  end

  def test_ensure_skp_redownloads_when_the_file_is_corrupt
    skp = "SKPBYTES"
    sha = Digest::SHA256.hexdigest(skp)
    client = FakeClient.new([tank(sha)], skp_bytes: skp, skp_sha: sha)
    Dir.mktmpdir do |dir|
      CCC.sync(client, dir)
      dest = CCC.ensure_skp(client, dir, "tank_a")
      File.binwrite(dest, "CORRUPTED") # bytes no longer match skpSha256
      File.write("#{dest}.sha256", "e" * 64)

      CCC.ensure_skp(client, dir, "tank_a")
      assert_equal 2, client.downloads
      assert_equal "SKPBYTES", File.binread(dest)
    end
  end

  def test_ensure_skp_checksum_mismatch_raises
    comp = tank("d" * 64)
    client = FakeClient.new([comp], skp_bytes: "REAL", skp_sha: "d" * 64)
    Dir.mktmpdir do |dir|
      CCC.sync(client, dir)
      assert_raises(CCC::Error) { CCC.ensure_skp(client, dir, "tank_a") }
    end
  end

  def test_ensure_skp_unknown_component_raises
    Dir.mktmpdir do |dir|
      CCC.sync(FakeClient.new([]), dir)
      assert_raises(CCC::Error) { CCC.ensure_skp(FakeClient.new([]), dir, "nope") }
    end
  end

  def test_primitive_only_component_has_no_skp_file
    comp = {
      "id" => "box_p", "name" => "Box", "category" => "boxes", "mountType" => "free",
      "widthM" => 0.5, "depthM" => 0.5, "heightM" => 0.5,
      "primitive" => { "shape" => "box" }, "hasSkp" => false
    }
    Dir.mktmpdir do |dir|
      client = FakeClient.new([comp])
      CCC.sync(client, dir)
      c = Library.load(index(dir)).first
      assert_nil Library.skp_path(c, index(dir)) # no file -> primitive fallback
      assert_equal({ "shape" => "box" }, c.primitive)
      assert_nil CCC.ensure_skp(client, dir, "box_p") # declares no file
    end
  end

  def test_remove_entry_deletes_index_entry_and_files
    skp = "SKPBYTES"
    sha = Digest::SHA256.hexdigest(skp)
    client = FakeClient.new([tank(sha)], skp_bytes: skp, skp_sha: sha)
    Dir.mktmpdir do |dir|
      CCC.sync(client, dir)
      dest = CCC.ensure_skp(client, dir, "tank_a")

      CCC.remove_entry(dir, "tank_a")

      assert_nil CCC.index_entry(dir, "tank_a")
      refute File.file?(dest)
      refute File.file?("#{dest}.sha256")
      refute File.file?(File.join(dir, "thumbs", "tank_a.png"))
      assert_equal [], Library.load(index(dir)) # index remains valid JSON
    end
  end

  def test_kind_flows_through_materialize
    comp = tank("a" * 64).merge("kind" => "assembly")
    Dir.mktmpdir do |dir|
      CCC.sync(FakeClient.new([comp]), dir)
      assert_equal "assembly", CCC.index_entry(dir, "tank_a")["kind"]
    end
  end

  def test_current_cache_dir_derives_from_session
    fake_settings = Class.new do
      def self.cloud_session
        { "user_id" => "u-123" }
      end
    end
    dir = CCC.current_cache_dir(fake_settings)
    assert_includes dir, "u-123"

    no_session = Class.new do
      def self.cloud_session
        nil
      end
    end
    assert_nil CCC.current_cache_dir(no_session)
  end
end
