# frozen_string_literal: true

require_relative "vector_math"

module ScanToSketchUp
  module Geometry
    # Resolves which Surface a parsed Opening cuts into. Primary path is a
    # direct hostSurfaceId match; when that id is "" or does not resolve,
    # falls back to geometric best-fit (SCANPKG_SPEC.md / CP-0001). Pure Ruby,
    # no SketchUp API -- unit-testable without loading SketchUp.
    module OpeningHostResolver
      module_function

      # Max perpendicular distance (meters) an opening corner may sit from a
      # candidate wall's plane and still count as "on" it. LiDAR/RoomPlan
      # noise is sub-centimeter; 2cm avoids false negatives without matching a
      # different, roughly-parallel wall a few cm away.
      PLANE_TOLERANCE_M = 0.02

      # Slack (meters) applied to the wall's width/height when checking that
      # the opening's local u/v footprint falls inside it -- lets an opening
      # flush with a wall edge still match despite float noise.
      BOUNDS_MARGIN_M = 0.01

      # Returns the Surface hosting +opening+, or nil if none qualifies.
      def resolve(opening, surfaces)
        find_by_id(opening, surfaces) || best_containing_surface(opening, surfaces)
      end

      def find_by_id(opening, surfaces)
        return nil if opening.host_surface_id.nil? || opening.host_surface_id.empty?

        surfaces.find { |s| s.id == opening.host_surface_id }
      end

      # Among all surfaces whose plane contains the opening's 4 corners within
      # tolerance AND whose local u/v extent contains the opening rectangle,
      # picks the tightest-fitting one (smallest max corner-to-plane distance).
      def best_containing_surface(opening, surfaces)
        corners = VectorMath.surface_corners(
          opening.origin_m, opening.u_axis, opening.v_axis,
          opening.width_m, opening.height_m
        )

        candidates = surfaces.filter_map do |surface|
          fit = fit_error(corners, surface)
          fit && [fit, surface]
        end
        return nil if candidates.empty?

        candidates.min_by { |fit, _| fit }.last
      end

      # nil when +surface+ does not qualify; otherwise the max perpendicular
      # corner-to-plane distance (smaller = tighter fit), used to break ties.
      def fit_error(corners, surface)
        u = VectorMath.normalize(surface.u_axis)
        v = VectorMath.normalize(surface.v_axis)
        n = VectorMath.normalize(surface.normal)

        offsets = corners.map { |c| VectorMath.sub(c, surface.origin_m) }
        plane_distances = offsets.map { |o| VectorMath.dot(o, n).abs }
        return nil if plane_distances.max > PLANE_TOLERANCE_M

        within_bounds = offsets.all? do |o|
          uu = VectorMath.dot(o, u)
          vv = VectorMath.dot(o, v)
          uu.between?(-BOUNDS_MARGIN_M, surface.width_m + BOUNDS_MARGIN_M) &&
            vv.between?(-BOUNDS_MARGIN_M, surface.height_m + BOUNDS_MARGIN_M)
        end
        return nil unless within_bounds

        plane_distances.max
      end
    end
  end
end
