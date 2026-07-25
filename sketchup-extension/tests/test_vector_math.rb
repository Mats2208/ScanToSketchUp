# frozen_string_literal: true

require_relative "test_helper"
require_relative File.join(SRC_DIR, "geometry", "vector_math")

class TestVectorMath < Minitest::Test
  VM = ScanToSketchUp::Geometry::VectorMath

  def test_cross_matches_wall_main_normal
    # wall_main in the fixture: uAxis [1,0,0], vAxis [0,0,1] => normal [0,-1,0].
    assert_equal [0.0, -1.0, 0.0], VM.cross([1.0, 0.0, 0.0], [0.0, 0.0, 1.0])
  end

  def test_cross_matches_floor_normal
    # floor: uAxis [1,0,0], vAxis [0,1,0] => normal [0,0,1].
    assert_equal [0.0, 0.0, 1.0], VM.cross([1.0, 0.0, 0.0], [0.0, 1.0, 0.0])
  end

  def test_dot_and_length
    assert_equal 0.0, VM.dot([1, 0, 0], [0, 1, 0])
    assert_in_delta 5.0, VM.length([3.0, 4.0, 0.0]), 1e-12
  end

  def test_normalize
    assert VM.close?([1.0, 0.0, 0.0], VM.normalize([4.0, 0.0, 0.0]))
  end

  def test_normalize_zero_raises
    assert_raises(ArgumentError) { VM.normalize([0.0, 0.0, 0.0]) }
  end

  def test_surface_corners_of_wall_main
    corners = VM.surface_corners([0.0, 0.0, 0.0], [1.0, 0.0, 0.0], [0.0, 0.0, 1.0], 4.0, 2.5)
    assert_equal [0.0, 0.0, 0.0], corners[0]
    assert_equal [4.0, 0.0, 0.0], corners[1]
    assert_equal [4.0, 0.0, 2.5], corners[2]
    assert_equal [0.0, 0.0, 2.5], corners[3]
  end

  def test_surface_corners_of_second_wall
    # wall_second: origin [0,0,0], uAxis [0,1,0], vAxis [0,0,1], 2.0 x 2.5.
    corners = VM.surface_corners([0.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0], 2.0, 2.5)
    assert_equal [0.0, 0.0, 0.0], corners[0]
    assert_equal [0.0, 2.0, 0.0], corners[1]
    assert_equal [0.0, 2.0, 2.5], corners[2]
    assert_equal [0.0, 0.0, 2.5], corners[3]
  end

  def test_project_point_onto_plane
    p = VM.project_point_onto_plane([1.0, 0.3, 2.0], [0.0, 0.0, 0.0], [0.0, -1.0, 0.0])
    assert_equal [1.0, 0.0, 2.0], p
  end

  def test_project_point_already_on_plane_is_unchanged
    p = VM.project_point_onto_plane([1.4, 0.0, 0.9], [0.0, 0.0, 0.0], [0.0, -1.0, 0.0])
    assert_equal [1.4, 0.0, 0.9], p
  end

  def test_box_corners_span_full_dimensions
    # proxy_002: center [0.35,0.9,0.3], dims [0.4,0.5,0.6], axes = world axes.
    corners = VM.box_corners([0.35, 0.9, 0.3], [1, 0, 0], [0, 1, 0], [0, 0, 1], [0.4, 0.5, 0.6])
    xs = corners.map { |c| c[0] }
    ys = corners.map { |c| c[1] }
    zs = corners.map { |c| c[2] }
    assert_in_delta 0.4, xs.max - xs.min, 1e-12
    assert_in_delta 0.5, ys.max - ys.min, 1e-12
    assert_in_delta 0.6, zs.max - zs.min, 1e-12
    assert_equal 8, corners.length
  end
end
