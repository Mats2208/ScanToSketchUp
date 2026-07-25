# frozen_string_literal: true

require_relative "furniture_math"
require_relative "coordinate_converter"
require_relative "../logging/logger"

module ScanToSketchUp
  module Geometry
    # Builds a generic furniture stand-in (BLG-13) for a classified object:
    # the part boxes from the pure FurnitureMath, placed with the proxy's own
    # oriented transform — so a rotated sofa stays rotated and every piece
    # takes the REAL detected dimensions. Only this file touches the SketchUp
    # API for furniture.
    #
    # Best-effort: build returns nil on any failure and the caller falls back
    # to the orange proxy box (the honest representation), never aborting the
    # import.
    module FurnitureBuilder
      DICTIONARY = "ScanToSketchUp"

      MATERIALS = {
        wood: { name: "ScanFurnitureWood", color: [166, 124, 82] },
        wood_dark: { name: "ScanFurnitureWoodDark", color: [118, 84, 54] },
        fabric: { name: "ScanFurnitureFabric", color: [122, 132, 148] },
        cushion: { name: "ScanFurnitureCushion", color: [152, 162, 178] },
        white: { name: "ScanFurnitureWhite", color: [238, 238, 234] },
        dark: { name: "ScanFurnitureDark", color: [48, 48, 52] },
        metal: { name: "ScanFurnitureMetal", color: [196, 199, 204] }
      }.freeze

      module_function

      # Builds the furniture group for +proxy+ inside +parent_entities+ and
      # returns it, or nil when the type/dims don't produce parts or a
      # SketchUp step fails (logged) — caller then builds the proxy box.
      def build(parent_entities, proxy, scan_id, index)
        # Real captures carry the object's OWN RoomPlan axes (vertical = local
        # Y, dims = [width, height, depth]); shapes build height along local
        # z. upright_frame remaps whatever convention arrives into z-up.
        frame = FurnitureMath.upright_frame(proxy.x_axis, proxy.y_axis, proxy.z_axis, proxy.dimensions_m)
        return nil unless frame

        parts = FurnitureMath.parts_for(proxy.type, frame[:dims])
        return nil if parts.nil? || parts.empty?

        group = parent_entities.add_group
        group.name = format("%02d %s (%s)", index, proxy.id, proxy.type)
        parts.each { |p| build_part(group, p) }
        group.transformation = placement_transform(proxy.center_m, frame)
        write_metadata(group, proxy, scan_id)

        group
      rescue StandardError => e
        Logging::Logger.warn("objeto #{proxy.id} (#{proxy.type}): mueble falló (#{e.message}); uso caja proxy")
        nil
      end

      # Each part is its own painted sub-group so materials stay per-part
      # (faces inherit from their group, same pattern as ProxyBuilder).
      def build_part(furniture, spec)
        sub = furniture.entities.add_group
        sub.name = spec[:name]
        box(sub.entities, spec[:min], spec[:max])
        paint(sub, MATERIALS[spec[:material]] || MATERIALS[:wood])
        sub
      end
      private_class_method :build_part

      # Axis-aligned box from min/max corners (meters, local frame): base face
      # at min z extruded up to max z (same technique as ProxyBuilder).
      def box(entities, min_m, max_m)
        x0, y0, z0 = min_m.map { |v| CoordinateConverter.meters_to_inches(v) }
        x1, y1, z1 = max_m.map { |v| CoordinateConverter.meters_to_inches(v) }
        face = entities.add_face(
          [
            Geom::Point3d.new(x0, y0, z0),
            Geom::Point3d.new(x1, y0, z0),
            Geom::Point3d.new(x1, y1, z0),
            Geom::Point3d.new(x0, y1, z0)
          ]
        )
        face.reverse! if face.normal.z < 0
        face.pushpull(z1 - z0)
      end
      private_class_method :box

      # Oriented placement like ProxyBuilder's, but with the UPRIGHT frame
      # (z-up remap of the object's own axes): local origin -> centerM.
      def placement_transform(center_m, frame)
        origin = Geom::Point3d.new(*CoordinateConverter.point(center_m))
        xaxis = Geom::Vector3d.new(*CoordinateConverter.vector(frame[:x]))
        yaxis = Geom::Vector3d.new(*CoordinateConverter.vector(frame[:y]))
        zaxis = Geom::Vector3d.new(*CoordinateConverter.vector(frame[:z]))
        Geom::Transformation.axes(origin, xaxis, yaxis, zaxis)
      end
      private_class_method :placement_transform

      def write_metadata(group, proxy, scan_id)
        group.set_attribute(DICTIONARY, "scanId", scan_id)
        group.set_attribute(DICTIONARY, "proxyId", proxy.id)
        group.set_attribute(DICTIONARY, "kind", "furniture")
        group.set_attribute(DICTIONARY, "type", proxy.type)
        group.set_attribute(DICTIONARY, "source", proxy.source)
        group.set_attribute(DICTIONARY, "confidence", proxy.confidence)
        group.set_attribute(DICTIONARY, "dimensionsM", proxy.dimensions_m)
      end
      private_class_method :write_metadata

      def paint(group, material)
        model = Sketchup.active_model
        mat = model.materials[material[:name]] || model.materials.add(material[:name])
        mat.color = Sketchup::Color.new(*material[:color])
        group.material = mat
      rescue StandardError
        nil # visualization is best-effort
      end
      private_class_method :paint
    end
  end
end
