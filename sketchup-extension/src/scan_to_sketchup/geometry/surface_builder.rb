# frozen_string_literal: true

require_relative "vector_math"
require_relative "coordinate_converter"
require_relative "opening_cutter"
require_relative "opening_fixture_builder"
require_relative "../logging/logger"

module ScanToSketchUp
  module Geometry
    # Turns a parsed ScanPkg::SceneParser::Surface into native SketchUp geometry.
    # This is the only surface code that touches the SketchUp API; the corner /
    # unit math it relies on lives in the pure VectorMath / CoordinateConverter
    # modules so it stays thin.
    #
    # Each surface becomes a Group containing one face (plus a push/pull solid
    # when thicknessM > 0). Scan metadata is stored on the group in a
    # "ScanToSketchUp" attribute dictionary for later debugging / proxy replace.
    module SurfaceBuilder
      DICTIONARY = "ScanToSketchUp"

      module_function

      # Builds +surface+ inside +parent_entities+ (a Sketchup::Entities, e.g. a
      # category group's entities) and returns the created Sketchup::Group.
      # +scan_id+ is stored for traceability. +index+ prefixes the group name so
      # the outline reads in a stable order. +room_ref+ is a point (meters) known
      # to be inside the room; it decides which way the wall thickness grows.
      # +openings+ (already resolved to host onto this surface, see
      # Commands::ImportScan#resolve_openings) are cut into the face before it
      # is extruded, so the hole tunnels through the full thickness.
      def build(parent_entities, surface, scan_id, index, room_ref = nil, openings: [])
        group = parent_entities.add_group
        group.name = format("%02d %s", index, surface.id)

        face = build_face(group, surface)
        if face&.valid?
          cut = cut_openings(group.entities, face, surface, openings)
          apply_thickness(face, surface, room_ref)
          build_opening_fixtures(group, cut, surface, room_ref)
        end
        write_metadata(group, surface, scan_id)

        group
      end

      # The surface face: the CP-0005 polygonM outline when present and valid,
      # else the widthM x heightM rectangle. A polygonM that SketchUp can't turn
      # into a single planar face (non-coplanar, self-intersecting) falls back to
      # the rectangle -- the bounding-box fields are always present, so a bad
      # polygon degrades gracefully instead of dropping the surface. Openings and
      # thickness then apply the same on either face.
      def build_face(group, surface)
        if surface.polygon_m && surface.polygon_m.length >= 3
          face = add_polygon_face(group.entities, surface.polygon_m)
          return face if face&.valid?

          group.entities.clear! # wipe any partial/failed polygon geometry
          Logging::Logger.warn("surface #{surface.id}: polygonM no formó una cara plana; uso el rectángulo")
        end
        group.entities.add_face(rectangle_points(surface))
      end
      private_class_method :build_face

      # add_face returns a single Face for a clean coplanar ring; anything else
      # (nil, or an Array when the ring is non-planar and SketchUp splits it)
      # counts as failure so the caller falls back to the rectangle.
      def add_polygon_face(entities, polygon_m)
        face = entities.add_face(polygon_m.map { |c| to_point(c) })
        face.is_a?(Sketchup::Face) ? face : nil
      rescue StandardError
        nil
      end
      private_class_method :add_polygon_face

      def rectangle_points(surface)
        VectorMath.surface_corners(
          surface.origin_m, surface.u_axis, surface.v_axis,
          surface.width_m, surface.height_m
        ).map { |c| to_point(c) }
      end
      private_class_method :rectangle_points

      # Cuts each already-host-resolved opening into +face+ before it gets
      # extruded, returning the openings whose cut succeeded (they get a
      # fixture later). A single bad opening (degenerate rectangle, out of
      # bounds) is logged and skipped -- never aborts the surface, let alone
      # the whole import (OpeningCutter.cut never raises, but this stays
      # defensive).
      def cut_openings(entities, face, surface, openings)
        openings.select do |opening|
          cut = OpeningCutter.cut(entities, face, opening, surface)
          unless cut
            Logging::Logger.warn(
              "opening #{opening.id}: no se pudo cortar en #{surface.id} (rectángulo fuera de límites o degenerado)"
            )
          end
          cut
        end
      end
      private_class_method :cut_openings

      # BLG-14: after the wall body exists, dress each successfully-cut
      # opening with its visible fixture (frame + glass for windows, frame +
      # leaf for doors) as a sub-group of the wall, so it moves with it.
      # OpeningFixtureBuilder is best-effort: on any failure the hole remains.
      def build_opening_fixtures(group, openings, surface, room_ref)
        openings.each do |opening|
          OpeningFixtureBuilder.build(group.entities, opening, surface, room_ref)
        end
      end
      private_class_method :build_opening_fixtures

      # Extrudes the wall body by thicknessM to the side OPPOSITE the room, so it
      # never intrudes into the living space or overlaps proxies/components.
      #
      # IMPORTANT: the sign of `normal` is NOT a reliable room-side cue — on real
      # LiDAR scans the same `[0,-1,0]` normal can face toward or away from the
      # interior (see chat/from-mac 2026-07-01-01). We therefore pick the side by
      # geometry (which side +room_ref+ is on) and extrude away from it. The
      # push/pull sign is resolved against the actual face normal so winding
      # never matters. Zero-thickness surfaces (floor/ceiling) stay a single face.
      def apply_thickness(face, surface, room_ref)
        return unless face.valid? # a failed/degenerate opening cut may have invalidated it
        return if surface.thickness_m.nil? || surface.thickness_m <= 0
        return unless face.respond_to?(:pushpull)

        distance = CoordinateConverter.meters_to_inches(surface.thickness_m)
        desired = extrude_direction(surface, room_ref)
        n = face.normal
        aligned = VectorMath.dot([n.x, n.y, n.z], desired) >= 0
        face.pushpull(aligned ? distance : -distance)
      end
      private_class_method :apply_thickness

      # Unit-ish direction (contract frame) the thickness should grow along:
      # away from +room_ref+. Falls back to +normal when the room reference is
      # unknown or coplanar with the surface.
      def extrude_direction(surface, room_ref)
        return surface.normal if room_ref.nil?

        to_room = VectorMath.sub(room_ref, surface.origin_m)
        d = VectorMath.dot(to_room, surface.normal)
        d > 0 ? VectorMath.scale(surface.normal, -1.0) : surface.normal
      end
      private_class_method :extrude_direction

      def write_metadata(group, surface, scan_id)
        group.set_attribute(DICTIONARY, "scanId", scan_id)
        group.set_attribute(DICTIONARY, "surfaceId", surface.id)
        group.set_attribute(DICTIONARY, "kind", "surface")
        group.set_attribute(DICTIONARY, "type", surface.type)
        group.set_attribute(DICTIONARY, "source", surface.source)
        group.set_attribute(DICTIONARY, "confidence", surface.confidence)
      end
      private_class_method :write_metadata

      def to_point(vec3_meters)
        Geom::Point3d.new(*CoordinateConverter.point(vec3_meters))
      end
      private_class_method :to_point
    end
  end
end
