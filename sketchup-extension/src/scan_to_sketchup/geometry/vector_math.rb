# frozen_string_literal: true

module ScanToSketchUp
  module Geometry
    # Pure 3D vector helpers. No SketchUp dependency so it is unit-testable with
    # a plain Ruby interpreter. All vectors are 3-element numeric arrays [x, y, z]
    # in the .scanpkg meters frame (right-handed, Z-up).
    module VectorMath
      module_function

      # Numerical tolerance for orthonormality / basis checks (unitless axes).
      EPSILON = 1e-6

      def add(a, b)
        [a[0] + b[0], a[1] + b[1], a[2] + b[2]]
      end

      def sub(a, b)
        [a[0] - b[0], a[1] - b[1], a[2] - b[2]]
      end

      def scale(a, s)
        [a[0] * s, a[1] * s, a[2] * s]
      end

      def dot(a, b)
        (a[0] * b[0]) + (a[1] * b[1]) + (a[2] * b[2])
      end

      def cross(a, b)
        [
          (a[1] * b[2]) - (a[2] * b[1]),
          (a[2] * b[0]) - (a[0] * b[2]),
          (a[0] * b[1]) - (a[1] * b[0])
        ]
      end

      def length(a)
        Math.sqrt(dot(a, a))
      end

      # Returns a unit-length copy of +a+. Raises on a zero-length vector, which
      # would indicate malformed scan data rather than an expected state.
      def normalize(a)
        len = length(a)
        raise ArgumentError, "cannot normalize a zero-length vector" if len < EPSILON

        scale(a, 1.0 / len)
      end

      # True when two vectors are equal within +tol+ per component.
      def close?(a, b, tol = EPSILON)
        (a[0] - b[0]).abs <= tol &&
          (a[1] - b[1]).abs <= tol &&
          (a[2] - b[2]).abs <= tol
      end

      # The four corners of an oriented rectangle, in winding order:
      #   origin, origin + u*w, origin + u*w + v*h, origin + v*h
      # (matches the surface convention in SCANPKG_SPEC.md 4.1). +u+ and +v+ are
      # normalized first so width/height are honored exactly.
      def surface_corners(origin, u_axis, v_axis, width, height)
        u = scale(normalize(u_axis), width)
        v = scale(normalize(v_axis), height)
        c0 = origin
        c1 = add(origin, u)
        c2 = add(c1, v)
        c3 = add(origin, v)
        [c0, c1, c2, c3]
      end

      # Projects +point+ onto the plane through +plane_origin+ with (not
      # necessarily unit) normal +plane_normal+. Used to snap an opening
      # rectangle exactly onto its host wall's plane before cutting, so small
      # upstream noise never breaks SketchUp's coplanarity check when adding
      # the inner loop.
      def project_point_onto_plane(point, plane_origin, plane_normal)
        n = normalize(plane_normal)
        d = dot(sub(point, plane_origin), n)
        sub(point, scale(n, d))
      end

      # The eight corners of an oriented box centered at +center+ with unit axes
      # x/y/z and full extents +dims+ = [dx, dy, dz]. Corners are center +/- half
      # extent along each axis (dimensionsM is a full extent, per SPEC 4.2).
      def box_corners(center, x_axis, y_axis, z_axis, dims)
        hx = scale(normalize(x_axis), dims[0] / 2.0)
        hy = scale(normalize(y_axis), dims[1] / 2.0)
        hz = scale(normalize(z_axis), dims[2] / 2.0)
        signs = [-1, 1]
        corners = []
        signs.each do |sx|
          signs.each do |sy|
            signs.each do |sz|
              corners << add(center, add(scale(hx, sx), add(scale(hy, sy), scale(hz, sz))))
            end
          end
        end
        corners
      end
    end
  end
end
