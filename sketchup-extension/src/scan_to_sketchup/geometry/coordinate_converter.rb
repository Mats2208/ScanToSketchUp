# frozen_string_literal: true

module ScanToSketchUp
  module Geometry
    # The ONE place unit conversion happens. Everything in the .scanpkg contract
    # is meters (see SCANPKG_SPEC.md 2). SketchUp's internal length unit is
    # inches, so all geometry lengths are converted here and nowhere else, to
    # avoid mixing meters / centimeters / millimeters / inches across the code.
    #
    # The .scanpkg frame is right-handed, Z-up — identical to SketchUp's model
    # frame — so axis/direction vectors map through unchanged; only scalar
    # lengths and point coordinates are scaled.
    #
    # This module is pure Ruby (no SketchUp API), so it is unit-testable. Callers
    # that build geometry wrap the returned inch values in SketchUp Geom points
    # (a raw Float in inches is what SketchUp's internal API expects).
    module CoordinateConverter
      # Exact factor: 1 meter = 1 / 0.0254 inches.
      METERS_TO_INCHES = 1.0 / 0.0254 # => 39.37007874015748

      module_function

      # Meters -> SketchUp internal length (inches).
      def meters_to_inches(meters)
        meters * METERS_TO_INCHES
      end

      # SketchUp internal length (inches) -> meters. Useful for round-tripping
      # measured geometry back for verification.
      def inches_to_meters(inches)
        inches / METERS_TO_INCHES
      end

      # A [x, y, z] point in meters -> [x, y, z] in inches. The tuple is what a
      # caller feeds to Geom::Point3d.new(*converted) inside SketchUp.
      def point(vec3_meters)
        [
          meters_to_inches(vec3_meters[0]),
          meters_to_inches(vec3_meters[1]),
          meters_to_inches(vec3_meters[2])
        ]
      end

      # An axis / direction vector is unitless and the frames match, so it passes
      # through unchanged. Provided as a named seam so intent is explicit at call
      # sites and a future frame change has a single place to live.
      def vector(axis)
        [axis[0], axis[1], axis[2]]
      end
    end
  end
end
