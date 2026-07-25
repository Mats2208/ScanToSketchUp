# frozen_string_literal: true

require_relative "test_helper"
require "json"
require "tmpdir"
require "fileutils"
require_relative File.join(SRC_DIR, "commands", "library_builder")

# Pure helpers of LibraryBuilder (no SketchUp API): id slugs, mount heuristic,
# index merge and the cloud metadata payload.
class TestLibraryBuilderPure < Minitest::Test
  LB = ScanToSketchUp::Commands::LibraryBuilder

  def test_slug_normalizes_and_deduplicates
    used = []
    assert_equal "tanque_80_gal", LB.send(:slug, " Tanque 80 gal ", used)
    assert_equal "tanque_80_gal_2", LB.send(:slug, "Tanque 80 GAL", used)
    assert_equal "component", LB.send(:slug, "!!!", used)
  end

  def test_guess_mount_heuristic
    assert_equal "floor", LB.send(:guess_mount, [0.5, 0.5, 1.8]) # tall -> floor
    assert_equal "wall", LB.send(:guess_mount, [1.0, 0.2, 0.5])  # thin -> wall
    assert_equal "free", LB.send(:guess_mount, [1.0, 0.9, 0.5])
  end

  def test_safe_dim_clamps_flat_selections
    assert_equal 0.001, LB.send(:safe_dim, 0.0)
    assert_equal 0.75, LB.send(:safe_dim, 0.75)
  end

  def test_merge_index_replaces_same_ids
    Dir.mktmpdir do |dir|
      LB.send(:merge_index, dir, [{ "componentId" => "a", "name" => "A v1" }])
      LB.send(:merge_index, dir, [{ "componentId" => "a", "name" => "A v2" },
                                  { "componentId" => "b", "name" => "B" }])
      data = JSON.parse(File.read(File.join(dir, "index.json")))
      names = data["components"].to_h { |c| [c["componentId"], c["name"]] }
      assert_equal({ "a" => "A v2", "b" => "B" }, names)
    end
  end

  def test_cloud_meta_includes_kind_for_assemblies
    Dir.mktmpdir do |dir|
      entry = { "componentId" => "asm", "name" => "Asm", "category" => "equipos",
                "kind" => "assembly", "mountType" => "free",
                "widthM" => 1.0, "depthM" => 1.0, "heightM" => 1.0 }
      meta = LB.send(:cloud_meta, entry, dir)
      assert_equal "assembly", meta["kind"]
      assert_equal "asm", meta["id"]

      plain = LB.send(:cloud_meta, entry.reject { |k, _| k == "kind" }, dir)
      refute plain.key?("kind") # .compact drops nil -> backend defaults it
    end
  end
end
