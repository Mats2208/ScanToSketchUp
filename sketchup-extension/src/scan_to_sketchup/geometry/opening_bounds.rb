# frozen_string_literal: true

require_relative "vector_math"

module ScanToSketchUp
  module Geometry
    # Clamps an opening's rectangle STRICTLY inside its host wall's rectangle,
    # in the wall's own u/v plane coordinates. Pure math, no SketchUp.
    #
    # Why: the hole is cut by drawing an inner face and erasing it, which only
    # works when the inner loop is strictly interior to the wall face. A door
    # whose sill sits exactly on the wall's bottom edge (RoomPlan emits doors
    # flush with the floor) shares that boundary — the erase trick then fails
    # and can even invalidate the wall face (losing its thickness extrusion).
    # Insetting the touching edges by EPS_M (1 mm, invisible at room scale)
    # makes every opening cuttable, and also tames rectangles that overflow
    # the wall due to scan noise.
    module OpeningBounds
      EPS_M = 0.001    # inset from the wall boundary; also the clamp margin
      MIN_SPAN_M = 0.02 # an opening thinner than this after clamping is noise

      module_function

      # Returns { origin_m:, u:, v:, width_m:, height_m: } — the clamped
      # rectangle ON the host plane, axes = the host's normalized u/v — or nil
      # when the opening is degenerate or the clamped rectangle vanishes.
      # The result's corner convention matches VectorMath.surface_corners.
      def clamped(opening, host_surface)
        hu = VectorMath.normalize(host_surface.u_axis)
        hv = VectorMath.normalize(host_surface.v_axis)

        a_range, b_range = plane_extents(opening, host_surface, hu, hv)
        a0 = clamp(a_range[0], EPS_M, host_surface.width_m - EPS_M)
        a1 = clamp(a_range[1], EPS_M, host_surface.width_m - EPS_M)
        b0 = clamp(b_range[0], EPS_M, host_surface.height_m - EPS_M)
        b1 = clamp(b_range[1], EPS_M, host_surface.height_m - EPS_M)
        return nil if (a1 - a0) < MIN_SPAN_M || (b1 - b0) < MIN_SPAN_M

        origin = VectorMath.add(
          host_surface.origin_m,
          VectorMath.add(VectorMath.scale(hu, a0), VectorMath.scale(hv, b0))
        )
        { origin_m: origin, u: hu, v: hv, width_m: a1 - a0, height_m: b1 - b0 }
      rescue ArgumentError
        nil # zero-length axis somewhere: malformed data, skip the opening
      end

      # The opening corners' bounding interval in the host's (u, v) plane
      # coordinates. Using the bbox (not the raw quad) also squares up any
      # slight in-plane rotation noise between opening and wall axes.
      def plane_extents(opening, host_surface, hu, hv)
        corners = VectorMath.surface_corners(
          opening.origin_m, opening.u_axis, opening.v_axis,
          opening.width_m, opening.height_m
        )
        as = []
        bs = []
        corners.each do |c|
          rel = VectorMath.sub(c, host_surface.origin_m)
          as << VectorMath.dot(rel, hu)
          bs << VectorMath.dot(rel, hv)
        end
        [[as.min, as.max], [bs.min, bs.max]]
      end
      private_class_method :plane_extents

      def clamp(value, lo, hi)
        return lo if value < lo
        return hi if value > hi

        value
      end
      private_class_method :clamp
    end
  end
end
