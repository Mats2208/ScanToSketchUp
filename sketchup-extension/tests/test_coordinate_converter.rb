# frozen_string_literal: true

require_relative "test_helper"
require_relative File.join(SRC_DIR, "geometry", "coordinate_converter")

class TestCoordinateConverter < Minitest::Test
  CC = ScanToSketchUp::Geometry::CoordinateConverter

  # Known values from the brief. SketchUp's internal unit is inches, 1 m = 1/0.0254 in.
  def test_meters_to_inches_known_values
    assert_in_delta 39.37007874, CC.meters_to_inches(1.0),  1e-6
    assert_in_delta 98.42519685, CC.meters_to_inches(2.5),  1e-6
    assert_in_delta 189.7637795, CC.meters_to_inches(4.82), 1e-6
    assert_in_delta 3.937007874, CC.meters_to_inches(0.10), 1e-6 # 10 cm
  end

  def test_one_inch_is_identity_internally
    # 1 inch expressed in the internal unit is exactly 1.0.
    assert_in_delta 1.0, CC.meters_to_inches(0.0254), 1e-9
  end

  def test_round_trip
    [1.0, 2.5, 4.82, 0.1].each do |m|
      assert_in_delta m, CC.inches_to_meters(CC.meters_to_inches(m)), 1e-9
    end
  end

  def test_point_scales_all_components
    got = CC.point([1.0, 2.5, 0.1])
    assert_in_delta 39.37007874, got[0], 1e-6
    assert_in_delta 98.42519685, got[1], 1e-6
    assert_in_delta 3.937007874, got[2], 1e-6
  end

  def test_axis_passes_through_unchanged
    assert_equal [0.0, -1.0, 0.0], CC.vector([0.0, -1.0, 0.0])
  end
end
