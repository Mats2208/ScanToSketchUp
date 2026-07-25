# frozen_string_literal: true

require_relative "../geometry/vector_math"

module ScanToSketchUp
  module ScanPkg
    # Parses a scene.json Hash into typed Surface / ProxyObject value objects
    # (shared/docs/SCANPKG_SPEC.md 4, shared/schemas/scene.schema.json).
    #
    # Pure Ruby, no SketchUp. Structural problems (missing keys, wrong
    # coordinate system const) raise ParseError; soft geometric issues (a basis
    # where cross(uAxis, vAxis) does not match the stated normal, a low
    # confidence) are collected as +warnings+ on the parsed Scene so the
    # importer can flag rather than reject them. Partial scans (a single wall +
    # floor, no second wall) are fully valid — see the sample-single-wall
    # fixture.
    module SceneParser
      class ParseError < StandardError; end

      EXPECTED_COORDINATE_SYSTEM = {
        "handedness" => "right",
        "xSemantic" => "wall-horizontal",
        "ySemantic" => "wall-outward",
        "zSemantic" => "up"
      }.freeze

      # A planar surface (wall / floor / ceiling / surface). Rectangular by
      # default (widthM x heightM). +polygon_m+ (0.1.2, CP-0005) is the optional
      # true outline for non-rectangular surfaces; nil when absent/malformed, in
      # which case the builder falls back to the rectangle.
      Surface = Struct.new(
        :id, :type, :origin_m, :normal, :u_axis, :v_axis,
        :width_m, :height_m, :thickness_m, :source, :confidence, :polygon_m,
        keyword_init: true
      )

      # An oriented bounding box protruding from a surface (proxy).
      ProxyObject = Struct.new(
        :id, :type, :center_m, :x_axis, :y_axis, :z_axis,
        :dimensions_m, :source, :confidence,
        keyword_init: true
      )

      # A window/door/opening rectangle cut into a host wall (0.1.1, CP-0001).
      Opening = Struct.new(
        :id, :type, :host_surface_id, :origin_m, :normal, :u_axis, :v_axis,
        :width_m, :height_m, :source, :confidence,
        keyword_init: true
      )

      # The whole parsed scene plus any non-fatal warnings.
      Scene = Struct.new(
        :format_version, :origin_m, :surfaces, :objects, :openings, :warnings,
        keyword_init: true
      )

      module_function

      def parse(scene)
        raise ParseError, "scene must be a Hash" unless scene.is_a?(Hash)

        warnings = []
        validate_coordinate_system(scene["coordinateSystem"])

        surfaces = fetch_array(scene, "surfaces").map { |s| parse_surface(s, warnings) }
        objects = fetch_array(scene, "objects").map { |o| parse_object(o, warnings) }
        # openings is optional (0.1.1 additive) -- a 0.1.0 package has no such
        # key at all, and that must parse fine with openings == [], not raise.
        openings = scene.key?("openings") ? fetch_array(scene, "openings").map { |o| parse_opening(o, warnings) } : []

        Scene.new(
          format_version: scene["formatVersion"],
          origin_m: vec3(scene, "originM"),
          surfaces: surfaces,
          objects: objects,
          openings: openings,
          warnings: warnings
        )
      end

      def validate_coordinate_system(coord)
        raise ParseError, "missing coordinateSystem" unless coord.is_a?(Hash)

        EXPECTED_COORDINATE_SYSTEM.each do |key, expected|
          actual = coord[key]
          next if actual == expected

          raise ParseError, "coordinateSystem.#{key} must be #{expected.inspect}, got #{actual.inspect}"
        end
      end
      private_class_method :validate_coordinate_system

      def parse_surface(surface, warnings)
        require_keys(surface, %w[id type originM normal uAxis vAxis widthM heightM thicknessM source confidence], "surface")

        parsed = Surface.new(
          id: surface["id"],
          type: surface["type"],
          origin_m: vec3(surface, "originM"),
          normal: vec3(surface, "normal"),
          u_axis: vec3(surface, "uAxis"),
          v_axis: vec3(surface, "vAxis"),
          width_m: num(surface, "widthM"),
          height_m: num(surface, "heightM"),
          thickness_m: num(surface, "thicknessM"),
          source: surface["source"],
          confidence: num(surface, "confidence"),
          polygon_m: parse_polygon(surface, warnings)
        )

        check_basis(parsed, warnings)
        parsed
      end
      private_class_method :parse_surface

      # polygonM (0.1.2, CP-0005) is OPTIONAL: the real outline of a
      # non-rectangular surface as an ordered ring of >= 3 coplanar vector3 in
      # the scene frame. Unlike the required rectangle fields, a malformed
      # polygonM must never abort the import -- the builder always has the
      # bounding rectangle to fall back on -- so structural problems here are a
      # warning + nil, not a ParseError. Absent key -> nil (a 0.1.1 package).
      def parse_polygon(surface, warnings)
        return nil unless surface.key?("polygonM")

        poly = surface["polygonM"]
        unless poly.is_a?(Array) && poly.length >= 3
          warnings << "surface #{surface['id']}: polygonM must be an array of >= 3 points, ignoring (using rectangle)"
          return nil
        end

        poly.map do |p|
          unless p.is_a?(Array) && p.length == 3 && p.all? { |n| n.is_a?(Numeric) }
            warnings << "surface #{surface['id']}: polygonM has a non-vector3 vertex #{p.inspect}, ignoring (using rectangle)"
            return nil
          end
          [p[0].to_f, p[1].to_f, p[2].to_f]
        end
      end
      private_class_method :parse_polygon

      # hostSurfaceId "" is valid here (means "unknown, resolve geometrically")
      # -- require_keys only checks presence of the key, not its value, so an
      # empty string parses cleanly. Resolving an empty/unresolvable id is the
      # host-lookup's job (Geometry::OpeningHostResolver), not the parser's.
      def parse_opening(opening, warnings)
        require_keys(
          opening,
          %w[id type hostSurfaceId originM normal uAxis vAxis widthM heightM source confidence],
          "opening"
        )

        parsed = Opening.new(
          id: opening["id"],
          type: opening["type"],
          host_surface_id: opening["hostSurfaceId"],
          origin_m: vec3(opening, "originM"),
          normal: vec3(opening, "normal"),
          u_axis: vec3(opening, "uAxis"),
          v_axis: vec3(opening, "vAxis"),
          width_m: num(opening, "widthM"),
          height_m: num(opening, "heightM"),
          source: opening["source"],
          confidence: num(opening, "confidence")
        )

        check_basis(parsed, warnings)
        parsed
      end
      private_class_method :parse_opening

      def parse_object(object, warnings)
        require_keys(object, %w[id type centerM xAxis yAxis zAxis dimensionsM source confidence], "object")

        parsed = ProxyObject.new(
          id: object["id"],
          type: object["type"],
          center_m: vec3(object, "centerM"),
          x_axis: vec3(object, "xAxis"),
          y_axis: vec3(object, "yAxis"),
          z_axis: vec3(object, "zAxis"),
          dimensions_m: vec3(object, "dimensionsM"),
          source: object["source"],
          confidence: num(object, "confidence")
        )

        dims = parsed.dimensions_m
        if dims.any? { |d| d <= 0 }
          warnings << "object #{parsed.id} has a non-positive dimension #{dims.inspect}"
        end
        parsed
      end
      private_class_method :parse_object

      # Contract convention: cross(uAxis, vAxis) == normal. A mismatch does not
      # stop the import (the scanner may have a slightly non-orthonormal basis),
      # but it is worth flagging so the importer can warn on flipped faces.
      def check_basis(surface, warnings)
        expected_normal = Geometry::VectorMath.cross(surface.u_axis, surface.v_axis)
        return if Geometry::VectorMath.close?(expected_normal, surface.normal, 1e-3)

        warnings << "surface #{surface.id}: cross(uAxis, vAxis) #{expected_normal.inspect} " \
                    "does not match normal #{surface.normal.inspect}"
      end
      private_class_method :check_basis

      def require_keys(hash, keys, label)
        missing = keys.reject { |k| hash.key?(k) }
        return if missing.empty?

        raise ParseError, "#{label} missing field(s): #{missing.join(', ')}"
      end
      private_class_method :require_keys

      def fetch_array(hash, key)
        value = hash[key]
        raise ParseError, "#{key} must be an array" unless value.is_a?(Array)

        value
      end
      private_class_method :fetch_array

      def vec3(hash, key)
        v = hash[key]
        unless v.is_a?(Array) && v.length == 3 && v.all? { |n| n.is_a?(Numeric) }
          raise ParseError, "#{key} must be a 3-number array, got #{v.inspect}"
        end

        [v[0].to_f, v[1].to_f, v[2].to_f]
      end
      private_class_method :vec3

      def num(hash, key)
        v = hash[key]
        raise ParseError, "#{key} must be a number, got #{v.inspect}" unless v.is_a?(Numeric)

        v.to_f
      end
      private_class_method :num
    end
  end
end
