# frozen_string_literal: true

require "tmpdir"
require "fileutils"
require "base64"
require_relative "test_helper"
require_relative File.join(SRC_DIR, "components", "metadata_reader")
require_relative File.join(SRC_DIR, "components", "library")
require_relative File.join(SRC_DIR, "components", "compatibility_checker")

class TestComponents < Minitest::Test
  MR = ScanToSketchUp::Components::MetadataReader
  LIB = ScanToSketchUp::Components::Library
  CC = ScanToSketchUp::Components::CompatibilityChecker

  # --- MetadataReader ---

  def valid_entry
    {
      "componentId" => "tank_80gal_v1", "name" => "80 Gallon Tank", "category" => "tanks",
      "mountType" => "floor", "widthM" => 0.71, "depthM" => 0.69, "heightM" => 1.79,
      "primitive" => { "shape" => "cylinder" }
    }
  end

  def test_parse_valid
    c = MR.parse(valid_entry)
    assert_equal "tank_80gal_v1", c.component_id
    assert_equal "floor", c.mount_type
    assert_equal [0.71, 0.69, 1.79], c.dims_m
  end

  def test_parse_missing_field
    assert_raises(MR::ParseError) { MR.parse(valid_entry.reject { |k, _| k == "widthM" }) }
  end

  def test_parse_bad_mount_type
    assert_raises(MR::ParseError) { MR.parse(valid_entry.merge("mountType" => "roof")) }
  end

  # A single malformed entry (e.g. depthM: 0) must be skipped, never fatal.
  def test_load_skips_invalid_entries
    Dir.mktmpdir do |dir|
      index = File.join(dir, "index.json")
      good = valid_entry
      bad = valid_entry.merge("componentId" => "flat_thing", "depthM" => 0.0)
      File.write(index, JSON.generate("formatVersion" => "1.0.0", "components" => [good, bad]))
      comps = LIB.load(index)
      assert_equal ["tank_80gal_v1"], comps.map(&:component_id)
    end
  end

  def test_parse_requires_file_or_primitive
    entry = valid_entry.reject { |k, _| k == "primitive" }
    assert_raises(MR::ParseError) { MR.parse(entry) }
    assert MR.parse(entry.merge("file" => "tanks/x.skp"))
  end

  def test_parse_kind_defaults_to_component
    assert_equal "component", MR.parse(valid_entry).kind
    assert_equal "assembly", MR.parse(valid_entry.merge("kind" => "assembly")).kind
    assert_equal "component", MR.parse(valid_entry.merge("kind" => "whatever")).kind
  end

  # Listing the library must not re-encode thumbnails on every call — the memo
  # is keyed by (path, mtime), so only touching the PNG invalidates it.
  def test_thumb_data_uri_is_memoized_by_mtime
    Dir.mktmpdir do |dir|
      LIB.clear_thumb_cache!
      png = File.join(dir, "thumbs", "t.png")
      FileUtils.mkdir_p(File.dirname(png))
      File.binwrite(png, "PNG1")
      index = File.join(dir, "index.json")
      File.write(index, "{}")
      c = MR.parse(valid_entry.merge("thumb" => "thumbs/t.png"))

      first = LIB.thumb_data_uri(c, index)
      assert_includes first, Base64.strict_encode64("PNG1")
      assert_same first, LIB.thumb_data_uri(c, index) # cached object, no re-read

      File.binwrite(png, "PNG2")
      FileUtils.touch(png, mtime: Time.now + 5)
      assert_includes LIB.thumb_data_uri(c, index), Base64.strict_encode64("PNG2")
    ensure
      LIB.clear_thumb_cache!
    end
  end

  # --- Library (bundled index.json) ---

  def test_bundled_index_loads
    components = LIB.load
    assert components.length >= 3
    ids = components.map(&:component_id)
    assert_includes ids, "tank_80gal_v1"
    assert_includes ids, "panel_main_v1"
  end

  def test_find_and_filter
    components = LIB.load
    assert LIB.find(components, "panel_main_v1")
    assert_nil LIB.find(components, "nope")
    assert_equal 1, LIB.filter(components, category: "tanks").length
    assert_equal 1, LIB.filter(components, query: "panel").length
  end

  def test_effective_index_path_prefers_explicit_folder
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "index.json"), '{"components":[]}')
      assert_equal File.join(dir, "index.json"), LIB.effective_index_path(dir)
    end
  end

  def test_effective_index_path_falls_back_to_existing
    Dir.mktmpdir do |dir|
      # dir has no index.json -> must fall back to a real index (user or bundled).
      assert File.file?(LIB.effective_index_path(dir))
    end
  end

  def test_remove_entry_deletes_entry_skp_and_thumb
    Dir.mktmpdir do |dir|
      index = File.join(dir, "index.json")
      FileUtils.mkdir_p(File.join(dir, "equipos"))
      File.write(File.join(dir, "equipos", "a.skp"), "skp-bytes")
      FileUtils.mkdir_p(File.join(dir, "thumbs"))
      File.write(File.join(dir, "thumbs", "a.png"), "png-bytes")
      File.write(index, JSON.generate("components" => [
                    { "componentId" => "a", "name" => "A", "file" => "equipos/a.skp", "thumb" => "thumbs/a.png" }
                  ]))

      LIB.remove_entry(index, "a")

      data = JSON.parse(File.read(index))
      assert_empty data["components"]
      refute File.file?(File.join(dir, "equipos", "a.skp"))
      refute File.file?(File.join(dir, "thumbs", "a.png"))
    end
  end

  def test_remove_entry_refuses_to_touch_the_bundled_demo_index
    assert_raises(LIB::Error) { LIB.remove_entry(LIB.default_index_path, "anything") }
  end

  def test_remove_entry_on_missing_component_is_a_noop
    Dir.mktmpdir do |dir|
      index = File.join(dir, "index.json")
      File.write(index, JSON.generate("components" => []))
      LIB.remove_entry(index, "nope") # must not raise
      assert_equal [], JSON.parse(File.read(index))["components"]
    end
  end

  # .load supports a bare-Array index (no {"components": [...]} wrapper) as a
  # legacy format; remove_entry must not silently treat that as empty and
  # wipe the whole library on write-back.
  def test_remove_entry_handles_bare_array_index_format
    Dir.mktmpdir do |dir|
      index = File.join(dir, "index.json")
      File.write(index, JSON.generate([
                    { "componentId" => "a", "name" => "A" },
                    { "componentId" => "b", "name" => "B" }
                  ]))

      LIB.remove_entry(index, "a")

      data = JSON.parse(File.read(index))
      assert_equal ["b"], data["components"].map { |c| c["componentId"] }
    end
  end

  def test_metadata_reader_parses_thumb
    c = MR.parse(valid_entry.merge("thumb" => "thumbs/x.png"))
    assert_equal "thumbs/x.png", c.thumb
  end

  # --- CompatibilityChecker ---

  def test_within_tolerance
    cmp = CC.compare([0.7, 0.18, 1.05], [0.72, 0.18, 1.06], 0.05)
    assert cmp.within_tolerance
    assert_in_delta 0.02, cmp.max_abs_m, 1e-9
  end

  def test_out_of_tolerance
    cmp = CC.compare([0.7, 0.5, 1.05], [0.4, 0.5, 0.6], 0.05)
    refute cmp.within_tolerance
    assert_operator cmp.max_abs_m, :>, 0.05
  end

  def test_percent_computation
    cmp = CC.compare([1.1, 1.0, 1.0], [1.0, 1.0, 1.0], 0.2)
    # x differs by 0.1 on a 1.0 base => 10%.
    assert_in_delta 10.0, cmp.max_percent, 1e-6
  end

  def test_to_h_shape
    h = CC.to_h(CC.compare([0.7, 0.18, 1.05], [0.7, 0.18, 1.05], 0.05))
    assert h["withinTolerance"]
    assert_equal 0.0, h["absM"]
    assert h.key?("deltaM")
  end
end
