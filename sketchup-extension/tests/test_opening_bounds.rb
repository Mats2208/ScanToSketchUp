# frozen_string_literal: true

require_relative "test_helper"
require_relative File.join(SRC_DIR, "geometry", "opening_bounds")

# The clamp that makes every opening cuttable: strictly inside the wall
# rectangle, 1 mm off any boundary it touches (doors flush with the floor,
# scan-noise overflow past an edge).
class TestOpeningBounds < Minitest::Test
  OB = ScanToSketchUp::Geometry::OpeningBounds
  VM = ScanToSketchUp::Geometry::VectorMath

  FakeSurface = Struct.new(:id, :origin_m, :normal, :u_axis, :v_axis, :width_m, :height_m, :thickness_m,
                           keyword_init: true)
  FakeOpening = Struct.new(:id, :origin_m, :u_axis, :v_axis, :width_m, :height_m, keyword_init: true)

  def wall
    FakeSurface.new(
      id: "wall_main", origin_m: [0.0, 0.0, 0.0], normal: [0.0, -1.0, 0.0],
      u_axis: [1.0, 0.0, 0.0], v_axis: [0.0, 0.0, 1.0],
      width_m: 4.0, height_m: 2.5, thickness_m: 0.1
    )
  end

  def opening(origin:, width:, height:)
    FakeOpening.new(
      id: "opening_x", origin_m: origin, u_axis: [1.0, 0.0, 0.0], v_axis: [0.0, 0.0, 1.0],
      width_m: width, height_m: height
    )
  end

  def test_fully_interior_opening_is_unchanged
    b = OB.clamped(opening(origin: [1.4, 0.0, 0.9], width: 1.2, height: 1.0), wall)
    assert VM.close?(b[:origin_m], [1.4, 0.0, 0.9]), b[:origin_m].inspect
    assert_in_delta 1.2, b[:width_m], 1e-9
    assert_in_delta 1.0, b[:height_m], 1e-9
  end

  def test_door_flush_with_the_wall_bottom_is_inset_by_eps
    b = OB.clamped(opening(origin: [2.0, 0.0, 0.0], width: 0.9, height: 2.1), wall)
    assert VM.close?(b[:origin_m], [2.0, 0.0, 0.001]), b[:origin_m].inspect
    assert_in_delta 0.9, b[:width_m], 1e-9
    assert_in_delta 2.099, b[:height_m], 1e-9 # top edge untouched
  end

  def test_overflowing_opening_is_clamped_to_the_wall
    # Blows past the right edge (x 3.5..4.7 on a 4.0 wall) and below the floor.
    b = OB.clamped(opening(origin: [3.5, 0.0, -0.2], width: 1.2, height: 1.0), wall)
    assert VM.close?(b[:origin_m], [3.5, 0.0, 0.001]), b[:origin_m].inspect
    assert_in_delta 4.0 - 0.001 - 3.5, b[:width_m], 1e-9
    assert_in_delta 0.8 - 0.001, b[:height_m], 1e-9
  end

  def test_opening_fully_outside_the_wall_returns_nil
    assert_nil OB.clamped(opening(origin: [5.0, 0.0, 0.9], width: 1.0, height: 1.0), wall)
  end

  def test_sliver_after_clamping_returns_nil
    # Only 5 mm of the opening overlaps the wall: below MIN_SPAN_M.
    assert_nil OB.clamped(opening(origin: [3.995, 0.0, 0.9], width: 1.0, height: 1.0), wall)
  end

  def test_degenerate_axes_return_nil
    bad = opening(origin: [1.0, 0.0, 0.9], width: 1.0, height: 1.0)
    bad.u_axis = [0.0, 0.0, 0.0]
    assert_nil OB.clamped(bad, wall)
  end

  def test_axes_are_host_axes_normalized
    b = OB.clamped(opening(origin: [1.4, 0.0, 0.9], width: 1.2, height: 1.0), wall)
    assert VM.close?(b[:u], [1.0, 0.0, 0.0])
    assert VM.close?(b[:v], [0.0, 0.0, 1.0])
  end
end
