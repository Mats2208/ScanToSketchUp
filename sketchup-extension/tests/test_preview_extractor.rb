# frozen_string_literal: true

require_relative "test_helper"
require_relative File.join(SRC_DIR, "scanpkg", "preview_extractor")

class TestPreviewExtractor < Minitest::Test
  PE = ScanToSketchUp::ScanPkg::PreviewExtractor

  def test_data_uri_from_scanpkg_with_preview
    uri = PE.data_uri(Fixtures::CORNER_SCANPKG) # sample-wall-corner ships preview.png
    refute_nil uri
    assert uri.start_with?("data:image/png;base64,")
  end

  def test_nil_for_missing_file
    assert_nil PE.data_uri("/no/such/file.scanpkg")
    assert_nil PE.data_uri(nil)
  end

  # Listing scans must not unzip every package on every refresh — the memo is
  # keyed by (path, mtime, size).
  def test_data_uri_is_memoized_until_the_file_changes
    PE.clear_cache!
    first = PE.data_uri(Fixtures::CORNER_SCANPKG)
    assert_same first, PE.data_uri(Fixtures::CORNER_SCANPKG)
  ensure
    PE.clear_cache!
  end
end
