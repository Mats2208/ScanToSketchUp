# frozen_string_literal: true

require_relative "test_helper"
require_relative File.join(SRC_DIR, "scanpkg", "zip_reader")

class TestZipReader < Minitest::Test
  ZR = ScanToSketchUp::ScanPkg::ZipReader

  def test_lists_all_members
    ZR.open(Fixtures::CORNER_SCANPKG) do |zip|
      %w[manifest.json scene.json measurements.json reference_mesh.ply].each do |m|
        assert zip.include?(m), "expected member #{m}"
      end
    end
  end

  def test_inflated_members_match_unpacked_mirror
    ZR.open(Fixtures::CORNER_SCANPKG) do |zip|
      %w[manifest.json scene.json measurements.json].each do |member|
        expected = File.read(File.join(Fixtures::CORNER_DIR, member))
        got = zip.read(member).force_encoding(Encoding::UTF_8)
        assert_equal expected, got, "#{member} inflated content should match the unpacked mirror"
      end
    end
  end

  def test_reference_mesh_ply_inflates
    ZR.open(Fixtures::CORNER_SCANPKG) do |zip|
      ply = zip.read("reference_mesh.ply")
      assert ply.start_with?("ply\n"), "PLY should start with the magic line"
    end
  end

  def test_missing_member_raises
    ZR.open(Fixtures::CORNER_SCANPKG) do |zip|
      assert_raises(ZR::Error) { zip.read("does_not_exist.json") }
    end
  end

  def test_truncated_data_is_not_a_zip
    truncated = File.binread(Fixtures::CORNER_SCANPKG)[0, 100]
    assert_raises(ZR::Error) { ZR.new(truncated) }
  end

  def test_single_wall_fixture_also_reads
    ZR.open(Fixtures::SINGLE_SCANPKG) do |zip|
      assert zip.include?("scene.json")
      assert zip.read("scene.json").include?("wall_main")
    end
  end
end
