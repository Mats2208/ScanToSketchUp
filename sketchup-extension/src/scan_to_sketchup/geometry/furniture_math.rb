# frozen_string_literal: true

require_relative "vector_math"

module ScanToSketchUp
  module Geometry
    # Pure part-geometry for generic furniture (BLG-13). Given a RoomPlan
    # category (carried in objects[].type since 0.1.2 — see SCANPKG_SPEC §4.2
    # and CP-0006 "resolved") and the detected dimensionsM, computes the
    # axis-aligned part boxes of a low-poly stand-in: a table becomes top +
    # 4 legs, a chair seat + back + legs, etc. — every part derived from the
    # REAL detected extents, so two chairs of different sizes produce two
    # different chairs (no stretched clone).
    #
    # Local frame matches ProxyBuilder's: centered at the object center,
    # x/y/z along the object axes, dims are FULL extents. Every part is a
    # {name:, min: [x,y,z], max: [x,y,z], material: sym} box within
    # [-dims/2, +dims/2]. No SketchUp dependency (unit-testable);
    # FurnitureBuilder turns parts into entities.
    module FurnitureMath
      # RoomPlan cases we can represent. The set of incoming values is OPEN
      # (a future iOS may add cases): anything not here falls back to the
      # orange proxy box, same as "unknown_box".
      CATEGORIES = {
        "table" => :table,
        "chair" => :chair,
        "sofa" => :sofa,
        "bed" => :bed,
        "storage" => :storage,
        "television" => :television,
        "refrigerator" => :appliance,
        "oven" => :appliance,
        "stove" => :appliance,
        "dishwasher" => :appliance,
        "washerDryer" => :appliance,
        "sink" => :sink,
        "toilet" => :toilet,
        "bathtub" => :bathtub
      }.freeze

      # RoomPlan maps confidence .high -> 0.9, .medium -> 0.6, .low -> 0.3.
      # iOS originally recommended cutting at 0.5 (drop .low), but on real
      # captures (Cuarto Completo, 2026-07-16) half the room lands at .low
      # with clearly correct labels (nightstand as storage, sink, chair) — and
      # the box extents are measured regardless of label confidence. Product
      # call by Mateo: render .low as furniture too; only truly unclassified
      # objects keep the orange box.
      MIN_CONFIDENCE = 0.25

      MIN_DIM_M = 0.02 # degenerate extents: not worth furnishing

      module_function

      # Should this object be rendered as furniture (vs. the proxy box)?
      def eligible?(type, confidence)
        CATEGORIES.key?(type) && !confidence.nil? && confidence >= MIN_CONFIDENCE
      end

      # Re-orients an object's local frame so the returned z axis points UP in
      # the scene, permuting dims to [width, depth, height] to match.
      #
      # Why: the iOS producer exports the object's OWN RoomPlan axes
      # (RoomPlanSceneBuilder passes o.xAxis/yAxis/zAxis through), and for
      # real captures the vertical is the local **Y** axis (ARKit convention:
      # dimensions = [width, height, depth]) — while the shapes here build
      # height along local z. Rather than hardcoding either convention, pick
      # the local axis that maps closest to world +Z (works for real captures,
      # the synthetic z-up fixtures, and tilted objects alike), flip it upward
      # if needed, and rebuild a right-handed frame around it.
      #
      # Returns { x:, y:, z:, dims: [w, d, h] } or nil on degenerate axes.
      def upright_frame(x_axis, y_axis, z_axis, dims)
        return nil unless dims.is_a?(Array) && dims.length == 3

        axes = [
          [VectorMath.normalize(x_axis), dims[0].to_f],
          [VectorMath.normalize(y_axis), dims[1].to_f],
          [VectorMath.normalize(z_axis), dims[2].to_f]
        ]
        up_i = (0..2).max_by { |i| axes[i][0][2].abs }
        up_axis, up_dim = axes[up_i]
        up_axis = VectorMath.scale(up_axis, -1.0) if up_axis[2].negative?

        rest = axes.each_with_index.reject { |_, i| i == up_i }.map(&:first)
        new_x, x_dim = rest[0]
        y_dim = rest[1][1]
        # cross(z, x) is +/- the remaining axis; taking the cross (instead of
        # the raw axis) guarantees the frame stays right-handed after flips.
        new_y = VectorMath.cross(up_axis, new_x)

        { x: new_x, y: new_y, z: up_axis, dims: [x_dim, y_dim, up_dim] }
      rescue ArgumentError
        nil
      end

      # The part boxes for +type+ at +dims+ (full extents, meters), or nil
      # when the type is unsupported or the dims are degenerate — the caller
      # falls back to the proxy box.
      def parts_for(type, dims)
        shape = CATEGORIES[type]
        return nil unless shape
        return nil unless dims.is_a?(Array) && dims.length == 3 && dims.all? { |d| d.is_a?(Numeric) && d >= MIN_DIM_M }

        send("#{shape}_parts", dims[0], dims[1], dims[2])
      end

      # -- shapes ----------------------------------------------------------
      # All in the centered local frame: x in [-dx/2, dx/2], etc., z up.

      def table_parts(dx, dy, dz)
        hx = dx / 2.0
        hy = dy / 2.0
        hz = dz / 2.0
        top = clamp(0.2 * dz, 0.02, 0.06)
        leg = [0.07, 0.2 * dx, 0.2 * dy].min
        i = 0.02
        [
          part("top", [-hx, -hy, hz - top], [hx, hy, hz], :wood),
          *corner_legs(hx, hy, -hz, hz - top, leg, i)
        ]
      end
      private_class_method :table_parts

      def chair_parts(dx, dy, dz)
        hx = dx / 2.0
        hy = dy / 2.0
        hz = dz / 2.0
        seat_top = -hz + (0.45 * dz)
        seat = clamp(0.12 * dz, 0.03, 0.06)
        back = clamp(0.15 * dy, 0.03, 0.07)
        leg = [0.05, 0.2 * dx, 0.2 * dy].min
        [
          part("seat", [-hx, -hy, seat_top - seat], [hx, hy, seat_top], :cushion),
          # Backrest on the +y side (RoomPlan gives no facing; pick one).
          part("back", [-hx, hy - back, seat_top], [hx, hy, hz], :wood),
          *corner_legs(hx, hy, -hz, seat_top - seat, leg, 0.01)
        ]
      end
      private_class_method :chair_parts

      def sofa_parts(dx, dy, dz)
        hx = dx / 2.0
        hy = dy / 2.0
        hz = dz / 2.0
        base_top = -hz + (0.45 * dz)
        back = clamp(0.25 * dy, 0.08, 0.25)
        arm = clamp(0.12 * dx, 0.06, 0.25)
        arm_top = -hz + (0.75 * dz)
        [
          part("base", [-hx, -hy, -hz], [hx, hy, base_top], :fabric),
          part("back", [-hx, hy - back, base_top], [hx, hy, hz], :fabric),
          part("arm_left", [-hx, -hy, base_top], [-hx + arm, hy - back, arm_top], :fabric),
          part("arm_right", [hx - arm, -hy, base_top], [hx, hy - back, arm_top], :fabric)
        ]
      end
      private_class_method :sofa_parts

      def bed_parts(dx, dy, dz)
        hx = dx / 2.0
        hy = dy / 2.0
        hz = dz / 2.0
        frame_top = -hz + (0.35 * dz)
        mattress_top = -hz + (0.7 * dz)
        i = [0.03, 0.1 * dx, 0.1 * dy].min
        [
          part("frame", [-hx, -hy, -hz], [hx, hy, frame_top], :wood_dark),
          part("mattress", [-hx + i, -hy + i, frame_top], [hx - i, hy - i, mattress_top], :white)
        ]
      end
      private_class_method :bed_parts

      def storage_parts(dx, dy, dz)
        hx = dx / 2.0
        hy = dy / 2.0
        hz = dz / 2.0
        plinth = clamp(0.08 * dz, 0.02, 0.06)
        i = [0.02, 0.1 * dx, 0.1 * dy].min
        [
          part("plinth", [-hx + i, -hy + i, -hz], [hx - i, hy - i, -hz + plinth], :wood_dark),
          part("body", [-hx, -hy, -hz + plinth], [hx, hy, hz], :wood)
        ]
      end
      private_class_method :storage_parts

      def television_parts(dx, dy, dz)
        hx = dx / 2.0
        hy = dy / 2.0
        hz = dz / 2.0
        depth = [0.08, dy].min / 2.0
        stand = clamp(0.15 * dz, 0.02, 0.2)
        [
          part("screen", [-hx, -depth, -hz + stand], [hx, depth, hz], :dark),
          part("stand", [-0.3 * hx, -hy, -hz], [0.3 * hx, hy, -hz + stand], :dark)
        ]
      end
      private_class_method :television_parts

      def appliance_parts(dx, dy, dz)
        hx = dx / 2.0
        hy = dy / 2.0
        hz = dz / 2.0
        [part("body", [-hx, -hy, -hz], [hx, hy, hz], :metal)]
      end
      private_class_method :appliance_parts

      def sink_parts(dx, dy, dz)
        hx = dx / 2.0
        hy = dy / 2.0
        hz = dz / 2.0
        basin = clamp(0.25 * dz, 0.06, 0.25)
        [
          part("pedestal", [-0.4 * hx, -0.4 * hy, -hz], [0.4 * hx, 0.4 * hy, hz - basin], :white),
          part("basin", [-hx, -hy, hz - basin], [hx, hy, hz], :white)
        ]
      end
      private_class_method :sink_parts

      def toilet_parts(dx, dy, dz)
        hx = dx / 2.0
        hy = dy / 2.0
        hz = dz / 2.0
        tank = clamp(0.3 * dy, 0.08, 0.25)
        i = [0.04, 0.15 * dx].min
        [
          # Tank against the +y side, full height; bowl in front, lower.
          part("tank", [-hx, hy - tank, -hz], [hx, hy, hz], :white),
          part("bowl", [-hx + i, -hy, -hz], [hx - i, hy - tank, -hz + (0.62 * dz)], :white)
        ]
      end
      private_class_method :toilet_parts

      def bathtub_parts(dx, dy, dz)
        hx = dx / 2.0
        hy = dy / 2.0
        hz = dz / 2.0
        rim = clamp(0.12 * dz, 0.02, 0.08)
        i = [0.05, 0.15 * dx, 0.15 * dy].min
        [
          part("body", [-hx, -hy, -hz], [hx, hy, hz - rim], :white),
          # Rim ring look: a slightly inset top slab reads as the tub edge.
          part("rim", [-hx + i, -hy + i, hz - rim], [hx - i, hy - i, hz], :white)
        ]
      end
      private_class_method :bathtub_parts

      # -- helpers -----------------------------------------------------------

      def part(name, min, max, material)
        { name: name, min: min, max: max, material: material }
      end
      private_class_method :part

      # Four square legs of side +s+ inset +i+ from the corners, from z0 to z1.
      def corner_legs(hx, hy, z0, z1, s, i)
        xs = [[-hx + i, -hx + i + s], [hx - i - s, hx - i]]
        ys = [[-hy + i, -hy + i + s], [hy - i - s, hy - i]]
        legs = []
        xs.each_with_index do |(x0, x1), xi|
          ys.each_with_index do |(y0, y1), yi|
            legs << part("leg_#{xi}#{yi}", [x0, y0, z0], [x1, y1, z1], :wood_dark)
          end
        end
        legs
      end
      private_class_method :corner_legs

      def clamp(value, lo, hi)
        return lo if value < lo
        return hi if value > hi

        value
      end
      private_class_method :clamp
    end
  end
end
