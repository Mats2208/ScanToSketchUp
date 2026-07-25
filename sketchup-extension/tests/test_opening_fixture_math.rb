# frozen_string_literal: true

require_relative "test_helper"
require_relative File.join(SRC_DIR, "geometry", "opening_fixture_math")

# BLG-14: the pure point math behind window/door fixtures. The wall is the
# canonical wall_main (normal [0,-1,0], u +X, v +Z, thickness 0.15) with the
# room at +Y, so the tunnel grows toward -Y ("away").
class TestOpeningFixtureMath < Minitest::Test
  OFM = ScanToSketchUp::Geometry::OpeningFixtureMath
  VM = ScanToSketchUp::Geometry::VectorMath

  FakeSurface = Struct.new(:id, :origin_m, :normal, :u_axis, :v_axis, :width_m, :height_m, :thickness_m,
                           keyword_init: true)
  FakeOpening = Struct.new(:id, :type, :host_surface_id, :origin_m, :normal, :u_axis, :v_axis,
                           :width_m, :height_m, keyword_init: true)

  ROOM_REF = [2.0, 1.0, 0.0].freeze # room on +Y

  def wall(thickness: 0.15)
    FakeSurface.new(
      id: "wall_main", origin_m: [0.0, 0.0, 0.0], normal: [0.0, -1.0, 0.0],
      u_axis: [1.0, 0.0, 0.0], v_axis: [0.0, 0.0, 1.0],
      width_m: 4.0, height_m: 2.5, thickness_m: thickness
    )
  end

  def window(origin: [1.4, 0.0, 0.9], width: 1.2, height: 1.0)
    FakeOpening.new(
      id: "window_001", type: "window", host_surface_id: "wall_main",
      origin_m: origin, normal: [0.0, -1.0, 0.0],
      u_axis: [1.0, 0.0, 0.0], v_axis: [0.0, 0.0, 1.0], width_m: width, height_m: height
    )
  end

  def door(origin: [2.0, 0.0, 0.0], width: 0.9, height: 2.1)
    FakeOpening.new(
      id: "door_001", type: "door", host_surface_id: "wall_main",
      origin_m: origin, normal: [0.0, -1.0, 0.0],
      u_axis: [1.0, 0.0, 0.0], v_axis: [0.0, 0.0, 1.0], width_m: width, height_m: height
    )
  end

  # -- window ---------------------------------------------------------------

  def test_window_frame_outer_is_inset_by_gap_at_the_wall_plane
    spec = OFM.window_fixture(window, wall, ROOM_REF)
    # origin [1.4, 0, 0.9] + gap 0.002 along u and v; c = 0 (thickness > 0).
    assert VM.close?(spec[:frame][:outer][0], [1.402, 0.0, 0.902]), spec[:frame][:outer][0].inspect
    # far corner: + (1.2 - 2*0.002) wide, + (1.0 - 2*0.002) high
    assert VM.close?(spec[:frame][:outer][2], [1.4 + 1.198, 0.0, 0.9 + 0.998]), spec[:frame][:outer][2].inspect
  end

  def test_window_frame_inner_is_inset_by_gap_plus_frame_width
    spec = OFM.window_fixture(window, wall, ROOM_REF)
    assert VM.close?(spec[:frame][:inner][0], [1.452, 0.0, 0.952]), spec[:frame][:inner][0].inspect
  end

  def test_window_frame_extrudes_the_full_wall_thickness_away_from_the_room
    spec = OFM.window_fixture(window, wall, ROOM_REF)
    # room at +Y, normal [0,-1,0] -> away is -Y (same side the wall body grows)
    assert VM.close?(spec[:frame][:extrude], [0.0, -0.15, 0.0]), spec[:frame][:extrude].inspect
  end

  def test_window_glass_is_centered_in_the_tunnel
    spec = OFM.window_fixture(window, wall, ROOM_REF)
    # c = (0.15 - 0.006) / 2 = 0.072 along away (-Y)
    assert VM.close?(spec[:glass][:corners][0], [1.452, -0.072, 0.952]), spec[:glass][:corners][0].inspect
    assert VM.close?(spec[:glass][:extrude], [0.0, -0.006, 0.0]), spec[:glass][:extrude].inspect
  end

  def test_room_on_the_other_side_flips_the_fixture_direction
    room_at_minus_y = [2.0, -1.0, 0.0]
    spec = OFM.window_fixture(window, wall, room_at_minus_y)
    assert VM.close?(spec[:frame][:extrude], [0.0, 0.15, 0.0]), spec[:frame][:extrude].inspect
    assert VM.close?(spec[:glass][:corners][0], [1.452, 0.072, 0.952]), spec[:glass][:corners][0].inspect
  end

  def test_zero_thickness_wall_centers_a_default_depth_frame
    spec = OFM.window_fixture(window, wall(thickness: 0.0), ROOM_REF)
    # start = -0.025 along away (-Y) -> +Y side; depth = 0.05
    assert VM.close?(spec[:frame][:outer][0], [1.402, 0.025, 0.902]), spec[:frame][:outer][0].inspect
    assert VM.close?(spec[:frame][:extrude], [0.0, -0.05, 0.0]), spec[:frame][:extrude].inspect
  end

  def test_window_too_small_to_frame_returns_nil
    assert_nil OFM.window_fixture(window(width: 0.12, height: 0.12), wall, ROOM_REF)
  end

  def test_degenerate_axes_return_nil_instead_of_raising
    bad = window
    bad.u_axis = [0.0, 0.0, 0.0]
    assert_nil OFM.window_fixture(bad, wall, ROOM_REF)
  end

  # -- door -----------------------------------------------------------------

  def test_door_frame_is_a_u_open_at_the_floor
    spec = OFM.door_fixture(door, wall, ROOM_REF)
    poly = spec[:frame][:polygon]
    assert_equal 8, poly.length
    # The door sill is flush with the wall bottom, so the clamped base sits
    # EPS (1 mm) above it; both jambs start there (b = 0 -> z = 0.001).
    assert VM.close?(poly[0], [2.002, 0.0, 0.001]), poly[0].inspect
    assert VM.close?(poly[3], [2.898, 0.0, 0.001]), poly[3].inspect
    # Head outer edge: clamped height 2.099 - gap -> z = 0.001 + 2.097.
    assert VM.close?(poly[1], [2.002, 0.0, 2.098]), poly[1].inspect
  end

  def test_door_leaf_fits_inside_the_frame_with_clearances
    spec = OFM.door_fixture(door, wall, ROOM_REF)
    # a: gap+frame+leaf_gap = 0.055 from each side; b: floor clearance over the
    # clamped base (z = 0.001); centered in tunnel: c = (0.15-0.04)/2 = 0.055
    assert VM.close?(spec[:leaf][:corners][0], [2.055, -0.055, 0.013]), spec[:leaf][:corners][0].inspect
    assert VM.close?(spec[:leaf][:corners][2], [2.845, -0.055, 2.045]), spec[:leaf][:corners][2].inspect
    assert VM.close?(spec[:leaf][:extrude], [0.0, -0.04, 0.0]), spec[:leaf][:extrude].inspect
  end

  def test_door_handle_sits_near_the_far_edge_at_handle_height_toward_the_room
    spec = OFM.door_fixture(door, wall, ROOM_REF)
    handle = spec[:handle]
    refute_nil handle
    # a1 = leaf_a1(2.845) - 0.06 = 2.785; a0 = 2.785 - 0.12 = 2.665
    # b = 1.0 +/- 0.015 over the clamped base (z = 0.001); room-side face
    # of the leaf (c = 0.055 -> y = -0.055)
    assert VM.close?(handle[:corners][0], [2.665, -0.055, 0.986]), handle[:corners][0].inspect
    assert VM.close?(handle[:corners][2], [2.785, -0.055, 1.016]), handle[:corners][2].inspect
    # protrudes TOWARD the room (+Y here)
    assert VM.close?(handle[:extrude], [0.0, 0.045, 0.0]), handle[:extrude].inspect
  end

  def test_narrow_door_skips_the_handle_but_keeps_the_leaf
    spec = OFM.door_fixture(door(width: 0.25), wall, ROOM_REF)
    refute_nil spec
    refute_nil spec[:leaf]
    assert_nil spec[:handle]
  end

  def test_door_too_small_returns_nil
    assert_nil OFM.door_fixture(door(width: 0.12, height: 0.1), wall, ROOM_REF)
  end
end
