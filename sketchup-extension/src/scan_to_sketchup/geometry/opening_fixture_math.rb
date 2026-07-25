# frozen_string_literal: true

require_relative "vector_math"
require_relative "opening_bounds"

module ScanToSketchUp
  module Geometry
    # Pure geometry for the "literal" window/door fixtures (BLG-14): given an
    # opening already cut through a wall, computes the point rings (scene frame,
    # meters) for a perimeter frame + glass pane (window) or a U-frame + leaf +
    # handle (door). No SketchUp dependency, so it is unit-testable with plain
    # Ruby; OpeningFixtureBuilder turns these specs into entities.
    #
    # Local fixture frame: a point is base + u*a + v*b + away*c, where +base+ is
    # the opening origin projected onto the host wall plane, u/v are the
    # opening's normalized in-plane axes (v usually +Z, per SPEC 4.3), and
    # +away+ is the direction the wall thickness grows — away from the room,
    # same geometric rule as SurfaceBuilder#extrude_direction. The fixture
    # occupies c in [start, start + depth]: exactly the tunnel the through-cut
    # opened (depth = thicknessM), or a centered DEFAULT_DEPTH_M slab for
    # zero-thickness walls.
    module OpeningFixtureMath
      FRAME_GAP_M = 0.002          # clearance ring between tunnel and frame
      FRAME_WIDTH_M = 0.05         # visible frame border
      GLASS_THICKNESS_M = 0.006
      LEAF_THICKNESS_M = 0.04
      LEAF_GAP_M = 0.003           # clearance leaf-to-frame
      LEAF_FLOOR_CLEARANCE_M = 0.012
      DEFAULT_DEPTH_M = 0.05       # frame depth when the wall has no thickness
      HANDLE_HEIGHT_M = 1.0        # handle center above the opening bottom
      HANDLE_LENGTH_M = 0.12       # along u
      HANDLE_THICKNESS_M = 0.03    # along v
      HANDLE_PROTRUSION_M = 0.045  # toward the room
      HANDLE_EDGE_OFFSET_M = 0.06  # from the leaf's far vertical edge
      MIN_INNER_M = 0.05           # smallest inner span worth framing

      module_function

      # Frame ring + centered glass pane. Returns nil when the opening is too
      # small to frame or its axes are degenerate — the caller keeps the plain
      # hole (never an error: a fixture is decoration, the cut is the contract).
      #
      #   { frame: { outer: [4 pts], inner: [4 pts], extrude: vec3 },
      #     glass: { corners: [4 pts], extrude: vec3 } }
      def window_fixture(opening, host_surface, room_ref)
        ctx = context(opening, host_surface, room_ref)
        return nil unless ctx

        w = ctx[:w]
        h = ctx[:h]
        g = FRAME_GAP_M
        f = FRAME_WIDTH_M
        return nil if (w - 2 * (g + f)) < MIN_INNER_M || (h - 2 * (g + f)) < MIN_INNER_M

        glass_c = ctx[:start] + ((ctx[:depth] - GLASS_THICKNESS_M) / 2.0)
        {
          frame: {
            outer: rect(ctx, g, g, w - g, h - g, ctx[:start]),
            inner: rect(ctx, g + f, g + f, w - g - f, h - g - f, ctx[:start]),
            extrude: VectorMath.scale(ctx[:away], ctx[:depth])
          },
          glass: {
            corners: rect(ctx, g + f, g + f, w - g - f, h - g - f, glass_c),
            extrude: VectorMath.scale(ctx[:away], GLASS_THICKNESS_M)
          }
        }
      end

      # U-frame (jambs + head, no sill) + closed leaf + handle. Returns nil when
      # too small / degenerate; :handle is omitted when the leaf is too narrow
      # or short for it (the leaf alone still reads as a door).
      #
      #   { frame: { polygon: [8 pts], extrude: vec3 },
      #     leaf:  { corners: [4 pts], extrude: vec3 },
      #     handle: { corners: [4 pts], extrude: vec3 } }   # optional
      def door_fixture(opening, host_surface, room_ref)
        ctx = context(opening, host_surface, room_ref)
        return nil unless ctx

        w = ctx[:w]
        h = ctx[:h]
        g = FRAME_GAP_M
        f = FRAME_WIDTH_M

        leaf_a0 = g + f + LEAF_GAP_M
        leaf_a1 = w - g - f - LEAF_GAP_M
        leaf_b0 = LEAF_FLOOR_CLEARANCE_M
        leaf_b1 = h - g - f - LEAF_GAP_M
        return nil if (leaf_a1 - leaf_a0) < MIN_INNER_M || (leaf_b1 - leaf_b0) < MIN_INNER_M

        leaf_c = ctx[:start] + ((ctx[:depth] - LEAF_THICKNESS_M) / 2.0)
        spec = {
          frame: {
            polygon: u_frame_polygon(ctx, w, h, g, f),
            extrude: VectorMath.scale(ctx[:away], ctx[:depth])
          },
          leaf: {
            corners: rect(ctx, leaf_a0, leaf_b0, leaf_a1, leaf_b1, leaf_c),
            extrude: VectorMath.scale(ctx[:away], LEAF_THICKNESS_M)
          }
        }
        handle = handle_spec(ctx, leaf_a0, leaf_a1, leaf_b0, leaf_b1, leaf_c)
        spec[:handle] = handle if handle
        spec
      end

      # -- shared local-frame helpers -------------------------------------

      # Local frame + tunnel span, built on the SAME clamped rectangle the
      # cutter uses (OpeningBounds), so the frame always matches the actual
      # hole — including doors flush with the wall's bottom edge. Returns nil
      # on degenerate axes / vanished bounds: the fixture is simply skipped.
      def context(opening, host_surface, room_ref)
        bounds = OpeningBounds.clamped(opening, host_surface)
        return nil unless bounds

        {
          u: bounds[:u],
          v: bounds[:v],
          base: bounds[:origin_m],
          w: bounds[:width_m],
          h: bounds[:height_m],
          away: away_direction(host_surface, room_ref)
        }.merge(tunnel_span(host_surface))
      rescue ArgumentError
        nil
      end
      private_class_method :context

      # Same geometric rule as SurfaceBuilder#extrude_direction: thickness (and
      # therefore the opening tunnel) grows on the side opposite the room.
      def away_direction(surface, room_ref)
        n = VectorMath.normalize(surface.normal)
        return n if room_ref.nil?

        d = VectorMath.dot(VectorMath.sub(room_ref, surface.origin_m), n)
        d > 0 ? VectorMath.scale(n, -1.0) : n
      end
      private_class_method :away_direction

      def tunnel_span(host_surface)
        t = host_surface.thickness_m
        return { depth: t, start: 0.0 } if t && t > 0

        { depth: DEFAULT_DEPTH_M, start: -DEFAULT_DEPTH_M / 2.0 }
      end
      private_class_method :tunnel_span

      def point(ctx, a, b, c)
        p = VectorMath.add(ctx[:base], VectorMath.scale(ctx[:u], a))
        p = VectorMath.add(p, VectorMath.scale(ctx[:v], b))
        VectorMath.add(p, VectorMath.scale(ctx[:away], c))
      end
      private_class_method :point

      # Axis-aligned (in the opening's u/v frame) rectangle at depth +c+,
      # corners in winding order.
      def rect(ctx, a0, b0, a1, b1, c)
        [
          point(ctx, a0, b0, c),
          point(ctx, a1, b0, c),
          point(ctx, a1, b1, c),
          point(ctx, a0, b1, c)
        ]
      end
      private_class_method :rect

      # The door frame as one simple concave polygon (a U): up the left jamb,
      # across the head, down the right jamb, then back around the inner edge.
      # A single face avoids the ring+erase trick, which cannot make a hole
      # whose boundary touches the outer loop (the frame is open at the floor).
      def u_frame_polygon(ctx, w, h, g, f)
        [
          point(ctx, g, 0.0, ctx[:start]),
          point(ctx, g, h - g, ctx[:start]),
          point(ctx, w - g, h - g, ctx[:start]),
          point(ctx, w - g, 0.0, ctx[:start]),
          point(ctx, w - g - f, 0.0, ctx[:start]),
          point(ctx, w - g - f, h - g - f, ctx[:start]),
          point(ctx, g + f, h - g - f, ctx[:start]),
          point(ctx, g + f, 0.0, ctx[:start])
        ]
      end
      private_class_method :u_frame_polygon

      # Handle bar on the leaf's room-side face (c = leaf_c), near the far
      # vertical edge, extruding toward the room (against +away+). Returns nil
      # when it wouldn't fit — a handle-less leaf beats a clipped one.
      def handle_spec(ctx, leaf_a0, leaf_a1, leaf_b0, leaf_b1, leaf_c)
        ha1 = leaf_a1 - HANDLE_EDGE_OFFSET_M
        ha0 = ha1 - HANDLE_LENGTH_M
        return nil if ha0 < leaf_a0 + 0.01

        hb0 = HANDLE_HEIGHT_M - (HANDLE_THICKNESS_M / 2.0)
        hb1 = HANDLE_HEIGHT_M + (HANDLE_THICKNESS_M / 2.0)
        return nil if hb0 < leaf_b0 + 0.01 || hb1 > leaf_b1 - 0.01

        {
          corners: rect(ctx, ha0, hb0, ha1, hb1, leaf_c),
          extrude: VectorMath.scale(ctx[:away], -HANDLE_PROTRUSION_M)
        }
      end
      private_class_method :handle_spec
    end
  end
end
