# frozen_string_literal: true

require "tmpdir"
require_relative "test_helper"
require_relative File.join(File.expand_path("../tools", __dir__), "rbz_writer")
require_relative File.join(SRC_DIR, "scanpkg", "zip_reader")

class TestRbzWriter < Minitest::Test
  RW = ScanToSketchUp::Tools::RbzWriter
  ZR = ScanToSketchUp::ScanPkg::ZipReader

  def test_round_trips_through_zip_reader
    Dir.mktmpdir do |dir|
      out = File.join(dir, "test.rbz")
      entries = [
        ["scan_to_sketchup.rb", "# loader\n"],
        ["scan_to_sketchup/version.rb", "VERSION = 1\n"],
        ["components/index.json", '{"components":[]}']
      ]
      count = RW.write(out, entries)
      assert_equal 3, count

      ZR.open(out) do |zip|
        assert_equal "# loader\n", zip.read("scan_to_sketchup.rb")
        assert_equal "VERSION = 1\n", zip.read("scan_to_sketchup/version.rb")
        assert_equal '{"components":[]}', zip.read("components/index.json")
      end
    end
  end

  def test_collect_gathers_files
    ext_root = File.expand_path("../..", SRC_DIR) # sketchup-extension/
    entries = RW.collect(ext_root, "components", "")
    arcnames = entries.map(&:first)
    assert_includes arcnames, "components/index.json"
  end
end
