# frozen_string_literal: true

require "json"
require_relative "test_helper"
require_relative File.join(SRC_DIR, "scanpkg", "scene_parser")

class TestSceneParser < Minitest::Test
  SP = ScanToSketchUp::ScanPkg::SceneParser

  def corner_scene
    SP.parse(JSON.parse(File.read(File.join(Fixtures::CORNER_DIR, "scene.json"))))
  end

  def single_scene
    SP.parse(JSON.parse(File.read(File.join(Fixtures::SINGLE_DIR, "scene.json"))))
  end

  def opening_scene
    SP.parse(JSON.parse(File.read(File.join(Fixtures::OPENING_DIR, "scene.json"))))
  end

  def test_corner_has_three_surfaces_two_objects
    scene = corner_scene
    assert_equal 3, scene.surfaces.length
    assert_equal 2, scene.objects.length
    assert_empty scene.warnings, "fixture basis should be clean: #{scene.warnings.inspect}"
  end

  def test_wall_main_dimensions
    wall = corner_scene.surfaces.find { |s| s.id == "wall_main" }
    assert_equal "wall", wall.type
    assert_in_delta 4.0, wall.width_m, 1e-9
    assert_in_delta 2.5, wall.height_m, 1e-9
    assert_in_delta 0.1, wall.thickness_m, 1e-9
    assert_equal [0.0, -1.0, 0.0], wall.normal
    assert_in_delta 0.92, wall.confidence, 1e-9
  end

  def test_floor_and_second_wall_dimensions
    surfaces = corner_scene.surfaces
    floor = surfaces.find { |s| s.id == "floor" }
    second = surfaces.find { |s| s.id == "wall_second" }
    assert_in_delta 4.0, floor.width_m, 1e-9
    assert_in_delta 2.0, floor.height_m, 1e-9
    assert_in_delta 0.0, floor.thickness_m, 1e-9
    assert_in_delta 2.0, second.width_m, 1e-9
    assert_in_delta 2.5, second.height_m, 1e-9
    assert_equal [1.0, 0.0, 0.0], second.normal
  end

  def test_proxy_dimensions
    objects = corner_scene.objects
    p1 = objects.find { |o| o.id == "proxy_001" }
    p2 = objects.find { |o| o.id == "proxy_002" }
    assert_equal [1.2, 0.18, 1.1], p1.center_m
    assert_equal [0.7, 0.18, 1.05], p1.dimensions_m
    assert_equal [0.4, 0.5, 0.6], p2.dimensions_m
    assert_equal "unknown_box", p1.type
  end

  def test_partial_scan_single_wall
    # sample-single-wall: 2 surfaces (wall_main + floor), NO second wall, 1 proxy.
    scene = single_scene
    assert_equal 2, scene.surfaces.length
    assert_equal 1, scene.objects.length
    assert_nil scene.surfaces.find { |s| s.id == "wall_second" }
  end

  def test_real_corner_fixture_with_ceiling_and_no_objects
    # real-corner-01: real LiDAR scan — 4 surfaces incl. ceiling, 0 objects.
    scene = ScanToSketchUp::ScanPkg::SceneParser.parse(
      JSON.parse(File.read(File.join(Fixtures::REAL_CORNER_DIR, "scene.json")))
    )
    assert_equal 4, scene.surfaces.length
    assert_empty scene.objects
    assert scene.surfaces.find { |s| s.type == "ceiling" }
    # Real data has slight basis noise; parser must accept it (warnings allowed).
  end

  def test_rejects_wrong_coordinate_system
    bad = JSON.parse(File.read(File.join(Fixtures::CORNER_DIR, "scene.json")))
    bad["coordinateSystem"]["zSemantic"] = "down"
    assert_raises(SP::ParseError) { SP.parse(bad) }
  end

  def test_flags_basis_mismatch_as_warning
    bad = JSON.parse(File.read(File.join(Fixtures::CORNER_DIR, "scene.json")))
    bad["surfaces"][0]["normal"] = [0.0, 1.0, 0.0] # flipped vs cross(u,v)
    scene = SP.parse(bad)
    refute_empty scene.warnings
  end

  # --- openings[] (CP-0001, 0.1.1) -------------------------------------------

  def test_opening_parses_with_host_and_basis
    scene = opening_scene
    opening = scene.openings.find { |o| o.id == "window_001" }
    refute_nil opening
    assert_equal "window", opening.type
    assert_equal "wall_main", opening.host_surface_id
    assert_in_delta 1.2, opening.width_m, 1e-9
    assert_in_delta 1.0, opening.height_m, 1e-9
    assert_empty scene.warnings, "clean basis should not warn: #{scene.warnings.inspect}"
  end

  def test_openings_absent_defaults_to_empty_array
    # sample-single-wall (0.1.0) has no "openings" key at all.
    assert_equal [], single_scene.openings
  end

  def test_opening_basis_mismatch_is_a_warning_not_an_error
    bad = JSON.parse(File.read(File.join(Fixtures::OPENING_DIR, "scene.json")))
    bad["openings"][0]["normal"] = [0.0, 1.0, 0.0] # flipped
    scene = SP.parse(bad)
    refute_empty scene.warnings
  end

  def test_opening_with_empty_host_surface_id_parses_fine
    bad = JSON.parse(File.read(File.join(Fixtures::OPENING_DIR, "scene.json")))
    bad["openings"][0]["hostSurfaceId"] = ""
    scene = SP.parse(bad)
    assert_equal "", scene.openings.first.host_surface_id
  end

  def test_opening_missing_required_field_raises
    bad = JSON.parse(File.read(File.join(Fixtures::OPENING_DIR, "scene.json")))
    bad["openings"][0].delete("widthM")
    assert_raises(SP::ParseError) { SP.parse(bad) }
  end

  # --- surface.polygonM (CP-0005, 0.1.2) ------------------------------------

  # L-shaped floor: 6-vertex ring, coplanar (z=0), in the scene frame.
  L_FLOOR_POLYGON = [
    [0.0, 0.0, 0.0], [4.0, 0.0, 0.0], [4.0, 2.0, 0.0],
    [2.0, 2.0, 0.0], [2.0, 3.0, 0.0], [0.0, 3.0, 0.0]
  ].freeze

  def scene_with_floor_polygon(polygon)
    hash = JSON.parse(File.read(File.join(Fixtures::CORNER_DIR, "scene.json")))
    hash["surfaces"].find { |s| s["id"] == "floor" }["polygonM"] = polygon
    hash
  end

  def test_polygon_absent_defaults_to_nil
    # The corner fixture (0.1.1) has no polygonM anywhere.
    corner_scene.surfaces.each { |s| assert_nil s.polygon_m, "#{s.id} should have no polygonM" }
  end

  def test_polygon_present_parses_as_point_ring
    scene = SP.parse(scene_with_floor_polygon(L_FLOOR_POLYGON.map(&:dup)))
    floor = scene.surfaces.find { |s| s.id == "floor" }
    assert_equal 6, floor.polygon_m.length
    assert_equal [4.0, 0.0, 0.0], floor.polygon_m[1]
    assert(floor.polygon_m.all? { |p| p.length == 3 && p.all?(Float) })
    # Rectangle fields (fallback) stay intact alongside the polygon.
    assert_in_delta 4.0, floor.width_m, 1e-9
    assert_empty scene.warnings
  end

  def test_polygon_too_few_points_warns_and_falls_back_to_nil
    scene = SP.parse(scene_with_floor_polygon([[0.0, 0.0, 0.0], [1.0, 0.0, 0.0]]))
    floor = scene.surfaces.find { |s| s.id == "floor" }
    assert_nil floor.polygon_m, "a <3-point polygon must be ignored (fall back to rectangle)"
    refute_empty scene.warnings
  end

  def test_polygon_with_bad_vertex_warns_and_falls_back_to_nil
    bad = [[0.0, 0.0, 0.0], [1.0, 0.0, 0.0], [1.0, 1.0]] # third vertex not vector3
    scene = SP.parse(scene_with_floor_polygon(bad))
    floor = scene.surfaces.find { |s| s.id == "floor" }
    assert_nil floor.polygon_m
    refute_empty scene.warnings
  end

  def test_polygon_non_array_warns_and_falls_back_to_nil
    scene = SP.parse(scene_with_floor_polygon("not-an-array"))
    assert_nil scene.surfaces.find { |s| s.id == "floor" }.polygon_m
    refute_empty scene.warnings
  end
end
