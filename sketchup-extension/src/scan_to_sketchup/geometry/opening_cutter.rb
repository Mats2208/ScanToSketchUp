# frozen_string_literal: true

require_relative "vector_math"
require_relative "coordinate_converter"
require_relative "opening_bounds"

module ScanToSketchUp
  module Geometry
    # Cuts a real hole for an Opening into a wall's flat Face, BEFORE it is
    # pushpull'd (SurfaceBuilder.apply_thickness runs after this). Technique:
    # draw a second, coplanar face strictly inside the wall face, then erase
    # it -- SketchUp's geometry engine leaves the shared boundary edges behind
    # as the outer face's inner loop (a hole). pushpull later extrudes every
    # loop, turning the hole into a through-tunnel. Milestone 1: zero-depth
    # through-cut, no frame/reveal.
    module OpeningCutter
      module_function

      # +entities+ must be the SAME Sketchup::Entities the wall's +face+ lives
      # in (i.e. the surface's own Group#entities). +host_surface+ is the
      # already-resolved Surface (for its plane). Returns true on success,
      # false when the cut could not be made (degenerate rectangle, points
      # not strictly interior, etc.) -- never raises; caller logs+skips on
      # false.
      def cut(entities, face, opening, host_surface)
        points = projected_points(opening, host_surface)
        return false if points.nil?

        inner = entities.add_face(points)
        return false if inner.nil? || !inner.valid?

        inner.erase!
        face.valid?
      rescue StandardError
        false
      end

      # The opening rectangle clamped STRICTLY inside the wall rectangle (see
      # OpeningBounds): a door sill flush with the wall's bottom edge would
      # otherwise share the boundary and break the erase trick — worse, it can
      # invalidate the wall face and silently lose the thickness extrusion.
      def projected_points(opening, host_surface)
        bounds = OpeningBounds.clamped(opening, host_surface)
        return nil if bounds.nil?

        VectorMath.surface_corners(
          bounds[:origin_m], bounds[:u], bounds[:v],
          bounds[:width_m], bounds[:height_m]
        ).map { |c| Geom::Point3d.new(*CoordinateConverter.point(c)) }
      end
      private_class_method :projected_points
    end
  end
end
