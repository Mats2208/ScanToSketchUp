# frozen_string_literal: true

require_relative "coordinate_converter"
require_relative "../scanpkg/ply_parser"

module ScanToSketchUp
  module Geometry
    # Builds a coarse reference mesh (parsed from reference_mesh.ply) into
    # SketchUp. This is a visual canvas, not editable primary geometry, so it is
    # optional and off by default. Uses Geom::PolygonMesh + add_faces_from_mesh
    # (no external dependency; the PLY is small ASCII).
    module MeshImporter
      DICTIONARY = "ScanToSketchUp"

      module_function

      # Builds +mesh+ (a ScanPkg::PlyParser::Mesh, coordinates in meters) inside
      # +parent_entities+ as a single group, and returns the group.
      def build(parent_entities, mesh, scan_id = nil)
        group = parent_entities.add_group
        group.name = "Scan Reference Mesh"

        polygon_mesh = Geom::PolygonMesh.new(mesh.vertex_count, mesh.face_count)
        mesh.vertices.each do |v|
          polygon_mesh.add_point(Geom::Point3d.new(*CoordinateConverter.point(v)))
        end
        mesh.faces.each do |indices|
          # PLY indices are 0-based; PolygonMesh point indices are 1-based.
          polygon_mesh.add_polygon(indices.map { |i| i + 1 })
        end

        group.entities.add_faces_from_mesh(polygon_mesh, 0)
        group.set_attribute(DICTIONARY, "kind", "reference_mesh")
        group.set_attribute(DICTIONARY, "scanId", scan_id) if scan_id
        group
      end
    end
  end
end
