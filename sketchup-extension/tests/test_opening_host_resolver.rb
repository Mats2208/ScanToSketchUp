# frozen_string_literal: true

require_relative "test_helper"
require_relative File.join(SRC_DIR, "geometry", "opening_host_resolver")

class TestOpeningHostResolver < Minitest::Test
  OHR = ScanToSketchUp::Geometry::OpeningHostResolver

  FakeSurface = Struct.new(:id, :origin_m, :normal, :u_axis, :v_axis, :width_m, :height_m, keyword_init: true)
  FakeOpening = Struct.new(:id, :host_surface_id, :origin_m, :normal, :u_axis, :v_axis, :width_m, :height_m,
                            keyword_init: true)

  def wall_main
    FakeSurface.new(
      id: "wall_main", origin_m: [0.0, 0.0, 0.0], normal: [0.0, -1.0, 0.0],
      u_axis: [1.0, 0.0, 0.0], v_axis: [0.0, 0.0, 1.0], width_m: 4.0, height_m: 2.5
    )
  end

  def window(host_id, origin: [1.4, 0.0, 0.9])
    FakeOpening.new(
      id: "window_001", host_surface_id: host_id, origin_m: origin, normal: [0.0, -1.0, 0.0],
      u_axis: [1.0, 0.0, 0.0], v_axis: [0.0, 0.0, 1.0], width_m: 1.2, height_m: 1.0
    )
  end

  def test_resolves_by_direct_id
    assert_equal wall_main.id, OHR.resolve(window("wall_main"), [wall_main]).id
  end

  def test_falls_back_to_geometry_when_id_empty
    assert_equal wall_main.id, OHR.resolve(window(""), [wall_main]).id
  end

  def test_falls_back_to_geometry_when_id_unresolvable
    assert_equal wall_main.id, OHR.resolve(window("does_not_exist"), [wall_main]).id
  end

  def test_returns_nil_when_no_wall_contains_it
    far_away = window("", origin: [1.4, 5.0, 0.9]) # off wall_main's plane
    assert_nil OHR.resolve(far_away, [wall_main])
  end

  def test_returns_nil_when_outside_wall_bounds
    outside = window("", origin: [3.7, 0.0, 0.9]) # width 1.2 blows past x=4.0
    assert_nil OHR.resolve(outside, [wall_main])
  end

  def test_returns_nil_for_empty_surfaces
    assert_nil OHR.resolve(window(""), [])
  end

  def test_picks_tightest_fitting_wall_when_multiple_qualify
    # A second wall coplanar with wall_main but offset just inside tolerance;
    # wall_main itself is an exact fit (0 distance) and must win.
    near_duplicate = FakeSurface.new(
      id: "wall_dup", origin_m: [0.0, 0.015, 0.0], normal: [0.0, -1.0, 0.0],
      u_axis: [1.0, 0.0, 0.0], v_axis: [0.0, 0.0, 1.0], width_m: 4.0, height_m: 2.5
    )
    resolved = OHR.resolve(window(""), [near_duplicate, wall_main])
    assert_equal "wall_main", resolved.id
  end
end
