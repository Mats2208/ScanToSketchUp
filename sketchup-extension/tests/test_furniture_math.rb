# frozen_string_literal: true

require_relative "test_helper"
require_relative File.join(SRC_DIR, "geometry", "furniture_math")

# BLG-13: generic furniture parts derived from the REAL detected dimensions.
# Categories arrive in objects[].type since 0.1.2 (CP-0006 resolved).
class TestFurnitureMath < Minitest::Test
  FM = ScanToSketchUp::Geometry::FurnitureMath

  # -- eligibility ----------------------------------------------------------

  def test_supported_type_with_high_confidence_is_eligible
    assert FM.eligible?("table", 0.9)
    assert FM.eligible?("washerDryer", 0.7)
  end

  def test_medium_and_low_confidence_are_eligible
    assert FM.eligible?("storage", 0.6) # RoomPlan .medium -> 0.6
    assert FM.eligible?("chair", 0.3)   # .low -> 0.3: box extents are still measured
  end

  def test_below_roomplan_low_falls_back_to_the_proxy_box
    refute FM.eligible?("chair", 0.2)
    refute FM.eligible?("chair", nil)
  end

  def test_unknown_types_are_never_eligible
    refute FM.eligible?("unknown_box", 0.9)
    refute FM.eligible?("hoverboard", 0.9) # open set: future cases fall back
  end

  # -- parts stay inside the detected bounding box ---------------------------

  def test_every_supported_category_stays_inside_its_bounding_box
    dims = [1.4, 0.8, 0.75]
    half = dims.map { |d| d / 2.0 + 1e-9 }
    FM::CATEGORIES.each_key do |type|
      parts = FM.parts_for(type, dims)
      refute_nil parts, "#{type} should produce parts"
      refute_empty parts, "#{type} should produce parts"
      parts.each do |p|
        3.times do |axis|
          assert_operator p[:min][axis], :>=, -half[axis], "#{type}/#{p[:name]} min axis #{axis}"
          assert_operator p[:max][axis], :<=, half[axis], "#{type}/#{p[:name]} max axis #{axis}"
          assert_operator p[:min][axis], :<, p[:max][axis], "#{type}/#{p[:name]} degenerate axis #{axis}"
        end
      end
    end
  end

  # -- shape sanity -----------------------------------------------------------

  def test_table_is_a_top_with_four_legs_reaching_the_floor
    parts = FM.parts_for("table", [1.4, 0.8, 0.75])
    assert_equal 5, parts.length
    top = parts.find { |p| p[:name] == "top" }
    assert_in_delta 0.375, top[:max][2], 1e-9 # top surface at +hz
    legs = parts.select { |p| p[:name].start_with?("leg_") }
    assert_equal 4, legs.length
    legs.each { |l| assert_in_delta(-0.375, l[:min][2], 1e-9) } # legs on the floor
  end

  def test_chair_back_reaches_the_top_and_seat_sits_at_mid_height
    parts = FM.parts_for("chair", [0.45, 0.5, 0.9])
    back = parts.find { |p| p[:name] == "back" }
    seat = parts.find { |p| p[:name] == "seat" }
    assert_in_delta 0.45, back[:max][2], 1e-9 # full height
    # seat top at 45% of dz from the floor: -0.45 + 0.405
    assert_in_delta(-0.045, seat[:max][2], 1e-9)
    assert_operator seat[:max][2], :<, back[:max][2]
  end

  def test_sofa_has_base_back_and_two_arms
    names = FM.parts_for("sofa", [1.8, 0.85, 0.8]).map { |p| p[:name] }
    assert_equal %w[base back arm_left arm_right], names
  end

  def test_television_screen_is_thin
    parts = FM.parts_for("television", [1.2, 0.4, 0.7])
    screen = parts.find { |p| p[:name] == "screen" }
    depth = screen[:max][1] - screen[:min][1]
    assert_operator depth, :<=, 0.08 + 1e-9
  end

  def test_appliance_is_a_single_full_body
    parts = FM.parts_for("refrigerator", [0.7, 0.7, 1.8])
    assert_equal 1, parts.length
    assert_equal [0.35, 0.35, 0.9], parts[0][:max]
  end

  # -- degenerate input --------------------------------------------------------

  def test_unsupported_type_returns_nil
    assert_nil FM.parts_for("unknown_box", [1.0, 1.0, 1.0])
  end

  def test_degenerate_dims_return_nil
    assert_nil FM.parts_for("table", [1.0, 0.0, 1.0])
    assert_nil FM.parts_for("table", [1.0, 1.0])
    assert_nil FM.parts_for("table", nil)
  end

  # -- upright_frame: remap any axis convention to z-up -----------------------

  VM = ScanToSketchUp::Geometry::VectorMath

  def test_z_up_frame_passes_through_unchanged
    f = FM.upright_frame([1, 0, 0], [0, 1, 0], [0, 0, 1], [1.0, 2.0, 3.0])
    assert VM.close?(f[:z], [0, 0, 1])
    assert VM.close?(f[:x], [1, 0, 0])
    assert VM.close?(f[:y], [0, 1, 0])
    assert_equal [1.0, 2.0, 3.0], f[:dims]
  end

  def test_real_capture_y_up_frame_is_remapped_with_height_from_dims1
    # Real Cuarto Completo table: yAxis = world up, dims = [w=1.44, h=0.8, d=0.69]
    f = FM.upright_frame([1, 0, 0], [0, 0, 1], [0, -1, 0], [1.44, 0.8, 0.69])
    assert VM.close?(f[:z], [0, 0, 1]), f[:z].inspect
    assert_equal [1.44, 0.69, 0.8], f[:dims] # [width, depth, HEIGHT]
    # right-handed: cross(x, y) == z
    assert VM.close?(VM.cross(f[:x], f[:y]), f[:z]), f.inspect
  end

  def test_down_pointing_vertical_axis_is_flipped_upward
    f = FM.upright_frame([1, 0, 0], [0, 0, -1], [0, 1, 0], [1.0, 2.0, 0.5])
    assert VM.close?(f[:z], [0, 0, 1]), f[:z].inspect
    assert VM.close?(VM.cross(f[:x], f[:y]), f[:z]), f.inspect
    assert_equal [1.0, 0.5, 2.0], f[:dims]
  end

  def test_in_plane_rotated_object_keeps_its_rotation
    # Real proxy_007: zAxis = [-0.27, -0.96, 0] (rotated in plan), yAxis up.
    s = Math.sqrt(0.27**2 + 0.96**2)
    zx = -0.27 / s
    zy = -0.96 / s
    f = FM.upright_frame([-zy, zx, 0], [0, 0, 1], [zx, zy, 0], [0.56, 1.12, 0.65])
    assert VM.close?(f[:z], [0, 0, 1])
    assert_in_delta 0.0, f[:x][2], 1e-9 # in-plane axes stay in-plane
    assert_equal [0.56, 0.65, 1.12], f[:dims]
  end

  def test_upright_frame_with_degenerate_axis_returns_nil
    assert_nil FM.upright_frame([0, 0, 0], [0, 1, 0], [0, 0, 1], [1, 1, 1])
    assert_nil FM.upright_frame([1, 0, 0], [0, 1, 0], [0, 0, 1], nil)
  end
end
