# frozen_string_literal: true

require "json"
require_relative "test_helper"
require_relative File.join(SRC_DIR, "geometry", "surface_builder")
require_relative File.join(SRC_DIR, "scanpkg", "scene_parser")
require_relative File.join(SRC_DIR, "commands", "import_scan")

# The wall-thickness side must be chosen by geometry (which side the room is on),
# NEVER by the raw sign of `normal`. See chat/from-mac 2026-07-01-01: on real
# scans the same [0,-1,0] normal can face toward or away from the interior.
class TestThicknessOrientation < Minitest::Test
  SB = ScanToSketchUp::Geometry::SurfaceBuilder
  IS = ScanToSketchUp::Commands::ImportScan
  VM = ScanToSketchUp::Geometry::VectorMath

  FakeSurface = Struct.new(:normal, :origin_m, keyword_init: true)

  def dir(normal, origin, room)
    SB.send(:extrude_direction, FakeSurface.new(normal: normal, origin_m: origin), room)
  end

  def test_room_on_plus_y_extrudes_toward_minus_y
    # Synthetic fixture: interior at +Y, wall normal [0,-1,0]. Body must go -Y.
    d = dir([0.0, -1.0, 0.0], [0.0, 0.0, 0.0], [0.0, 1.0, 0.0])
    assert VM.close?(d, [0.0, -1.0, 0.0]), d.inspect
  end

  def test_room_on_minus_y_extrudes_toward_plus_y
    # Real scan: interior at -Y, same normal [0,-1,0]. Body must go +Y (opposite).
    d = dir([0.0, -1.0, 0.0], [0.0, 0.0, 0.0], [0.0, -1.12, 0.0])
    assert VM.close?(d, [0.0, 1.0, 0.0]), d.inspect
  end

  def test_nil_room_reference_falls_back_to_normal
    d = dir([0.0, -1.0, 0.0], [0.0, 0.0, 0.0], nil)
    assert_equal [0.0, -1.0, 0.0], d
  end

  def test_room_reference_uses_floor_center_real_fixture
    scene = ScanToSketchUp::ScanPkg::SceneParser.parse(
      JSON.parse(File.read(File.join(Fixtures::REAL_CORNER_DIR, "scene.json")))
    )
    ref = IS.send(:room_reference, scene)
    # Real corner floor center sits well inside -Y.
    assert_operator ref[1], :<, -0.5, "room reference should be inside (-Y): #{ref.inspect}"
  end

  def test_real_wall_main_extrudes_away_from_room
    scene = ScanToSketchUp::ScanPkg::SceneParser.parse(
      JSON.parse(File.read(File.join(Fixtures::REAL_CORNER_DIR, "scene.json")))
    )
    ref = IS.send(:room_reference, scene)
    wall = scene.surfaces.find { |s| s.id == "wall_main" }
    d = SB.send(:extrude_direction, wall, ref)
    # Interior is -Y, so the body must grow toward +Y (dot with [0,1,0] > 0).
    assert_operator VM.dot(d, [0.0, 1.0, 0.0]), :>, 0, "wall body should grow away from the room"
  end
end
