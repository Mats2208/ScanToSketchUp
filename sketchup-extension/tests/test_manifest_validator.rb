# frozen_string_literal: true

require "json"
require_relative "test_helper"
require_relative File.join(SRC_DIR, "scanpkg", "manifest_validator")

class TestManifestValidator < Minitest::Test
  MV = ScanToSketchUp::ScanPkg::ManifestValidator

  def fixture_manifest
    JSON.parse(File.read(File.join(Fixtures::CORNER_DIR, "manifest.json")))
  end

  def test_fixture_manifest_is_valid
    result = MV.validate(fixture_manifest)
    assert result.ok?, "expected fixture manifest to validate, errors: #{result.errors.inspect}"
    assert_empty result.errors
    assert_empty result.warnings
  end

  def test_rejects_unsupported_major_version
    m = fixture_manifest.merge("formatVersion" => "1.0.0")
    result = MV.validate(m)
    refute result.ok?
    assert(result.errors.any? { |e| e.include?("unsupported formatVersion") })
  end

  def test_accepts_additive_patch_within_major_zero
    m = fixture_manifest.merge("formatVersion" => "0.1.5")
    assert MV.validate(m).ok?
  end

  def test_draft_status_is_a_warning_not_an_error
    m = fixture_manifest.merge("status" => "draft")
    result = MV.validate(m)
    assert result.ok?, "draft should not be an error"
    assert(result.warnings.any? { |w| w.include?("draft") })
  end

  def test_unknown_status_is_error
    m = fixture_manifest.merge("status" => "weird")
    refute MV.validate(m).ok?
  end

  def test_wrong_format_const_is_error
    m = fixture_manifest.merge("format" => "notscanpkg")
    refute MV.validate(m).ok?
  end

  def test_missing_required_field_is_error
    m = fixture_manifest.reject { |k, _| k == "scanId" }
    result = MV.validate(m)
    refute result.ok?
    assert(result.errors.any? { |e| e.include?("scanId") })
  end

  def test_parse_version
    assert_equal [0, 1, 0], MV.parse_version("0.1.0")
    assert_nil MV.parse_version("0.1")
    assert_nil MV.parse_version(nil)
  end

  def test_non_hash_raises
    assert_raises(ArgumentError) { MV.validate(nil) }
  end
end
