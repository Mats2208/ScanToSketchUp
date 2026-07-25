# frozen_string_literal: true

require_relative "test_helper"
require_relative File.join(SRC_DIR, "scanpkg", "ply_parser")

class TestPlyParser < Minitest::Test
  PP = ScanToSketchUp::ScanPkg::PlyParser

  def fixture_ply
    File.read(File.join(Fixtures::CORNER_DIR, "reference_mesh.ply"))
  end

  def test_parses_fixture_counts
    mesh = PP.parse(fixture_ply)
    assert_equal 28, mesh.vertex_count
    assert_equal 30, mesh.face_count
  end

  def test_vertices_are_triples
    mesh = PP.parse(fixture_ply)
    assert(mesh.vertices.all? { |v| v.length == 3 && v.all? { |n| n.is_a?(Float) } })
    # First vertex of the corner fixture is the origin.
    assert_equal [0.0, 0.0, 0.0], mesh.vertices.first
  end

  def test_faces_reference_valid_indices
    mesh = PP.parse(fixture_ply)
    max_index = mesh.faces.flatten.max
    assert_operator max_index, :<, mesh.vertex_count
    assert(mesh.faces.all? { |f| f.length >= 3 })
  end

  def test_rejects_non_ply
    assert_raises(PP::ParseError) { PP.parse("not a ply file") }
  end
end
