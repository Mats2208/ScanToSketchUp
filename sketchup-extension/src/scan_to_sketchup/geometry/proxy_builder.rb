# frozen_string_literal: true

require_relative "vector_math"
require_relative "coordinate_converter"

module ScanToSketchUp
  module Geometry
    # Turns a parsed ScanPkg::SceneParser::ProxyObject into an oriented box in
    # SketchUp. Proxies are coarse bounding volumes (unknown_box in 0.1.0); we
    # render them as a simple translucent box so the designer can see where
    # something protrudes and later replace it with a real component.
    #
    # Only this file touches the SketchUp API for proxies; the corner / unit math
    # comes from the pure VectorMath / CoordinateConverter modules.
    module ProxyBuilder
      DICTIONARY = "ScanToSketchUp"
      MATERIAL_NAME = "ScanProxy"
      MATERIAL_COLOR = [255, 170, 60].freeze # warm orange
      MATERIAL_ALPHA = 0.45

      module_function

      # Builds +proxy+ inside +parent_entities+ and returns the created Group.
      # The box is built axis-aligned in local space then placed with a single
      # transformation from the proxy's orthonormal axes and center, so the
      # orientation is exact regardless of how the axes are rotated.
      def build(parent_entities, proxy, scan_id, index)
        group = parent_entities.add_group
        group.name = format("%02d %s", index, proxy.id)

        build_local_box(group.entities, proxy.dimensions_m)
        group.transformation = placement_transform(proxy)
        paint(group)
        write_metadata(group, proxy, scan_id)

        group
      end

      # A box centered on the local origin, sized dimensionsM (full extents), so
      # the placement transform can map local origin -> centerM directly.
      def build_local_box(entities, dims)
        hx = CoordinateConverter.meters_to_inches(dims[0] / 2.0)
        hy = CoordinateConverter.meters_to_inches(dims[1] / 2.0)
        hz = CoordinateConverter.meters_to_inches(dims[2] / 2.0)

        base = [
          Geom::Point3d.new(-hx, -hy, -hz),
          Geom::Point3d.new(hx, -hy, -hz),
          Geom::Point3d.new(hx, hy, -hz),
          Geom::Point3d.new(-hx, hy, -hz)
        ]
        face = entities.add_face(base)
        # Extrude up +Z by the full height. Reverse the face first so the extrude
        # grows toward +Z (add_face on the -Z plane winds normal downward).
        face.reverse! if face.normal.z < 0
        face.pushpull(2 * hz)
      end
      private_class_method :build_local_box

      def placement_transform(proxy)
        origin = Geom::Point3d.new(*CoordinateConverter.point(proxy.center_m))
        xaxis = Geom::Vector3d.new(*CoordinateConverter.vector(proxy.x_axis))
        yaxis = Geom::Vector3d.new(*CoordinateConverter.vector(proxy.y_axis))
        zaxis = Geom::Vector3d.new(*CoordinateConverter.vector(proxy.z_axis))
        Geom::Transformation.axes(origin, xaxis, yaxis, zaxis)
      end
      private_class_method :placement_transform

      def paint(group)
        model = Sketchup.active_model
        material = model.materials[MATERIAL_NAME] || model.materials.add(MATERIAL_NAME)
        material.color = Sketchup::Color.new(*MATERIAL_COLOR)
        material.alpha = MATERIAL_ALPHA
        group.material = material
      rescue StandardError
        # Visualization is best-effort; never let a material issue fail the build.
        nil
      end
      private_class_method :paint

      def write_metadata(group, proxy, scan_id)
        group.set_attribute(DICTIONARY, "scanId", scan_id)
        group.set_attribute(DICTIONARY, "proxyId", proxy.id)
        group.set_attribute(DICTIONARY, "kind", "proxy")
        group.set_attribute(DICTIONARY, "type", proxy.type)
        group.set_attribute(DICTIONARY, "source", proxy.source)
        group.set_attribute(DICTIONARY, "confidence", proxy.confidence)
        group.set_attribute(DICTIONARY, "dimensionsM", proxy.dimensions_m)
      end
      private_class_method :write_metadata
    end
  end
end
