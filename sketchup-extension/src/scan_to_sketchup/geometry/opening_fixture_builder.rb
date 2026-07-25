# frozen_string_literal: true

require_relative "opening_fixture_math"
require_relative "vector_math"
require_relative "coordinate_converter"
require_relative "../logging/logger"

module ScanToSketchUp
  module Geometry
    # Builds the visible window/door fixture (BLG-14) inside an opening that
    # was already cut through its wall: frame + translucent glass for a
    # "window", U-frame + closed leaf + handle for a "door". Plain "opening"
    # stays a bare hole. Only this file touches the SketchUp API; the point
    # math lives in the pure OpeningFixtureMath.
    #
    # Everything is best-effort: the through-cut is the contract, the fixture
    # is decoration. Any failure logs a warning and leaves the hole — it never
    # aborts the surface, let alone the import.
    module OpeningFixtureBuilder
      DICTIONARY = "ScanToSketchUp"

      FRAME_MATERIAL = { name: "ScanFrame", color: [245, 244, 238], alpha: 1.0 }.freeze
      GLASS_MATERIAL = { name: "ScanGlass", color: [162, 202, 228], alpha: 0.35 }.freeze
      LEAF_MATERIAL = { name: "ScanDoor", color: [148, 106, 62], alpha: 1.0 }.freeze

      module_function

      # Builds the fixture for +opening+ inside +parent_entities+ (the host
      # wall surface's own Group#entities, so the fixture moves with its wall).
      # Returns the created Group, or nil when the type has no fixture, the
      # opening is too small (OpeningFixtureMath declined), or a SketchUp step
      # failed (logged).
      def build(parent_entities, opening, host_surface, room_ref)
        spec, method = fixture_for(opening, host_surface, room_ref)
        return nil unless spec

        public_send(method, parent_entities, opening, spec)
      rescue StandardError => e
        Logging::Logger.warn("opening #{opening.id}: fixture falló (#{e.message}); queda el hueco")
        nil
      end

      def fixture_for(opening, host_surface, room_ref)
        case opening.type
        when "window"
          [OpeningFixtureMath.window_fixture(opening, host_surface, room_ref), :build_window]
        when "door"
          [OpeningFixtureMath.door_fixture(opening, host_surface, room_ref), :build_door]
        else
          [nil, nil] # "opening" and anything unknown: the hole is the feature
        end
      end
      private_class_method :fixture_for

      def build_window(parent_entities, opening, spec)
        group = fixture_group(parent_entities, opening)
        part(group, "frame", FRAME_MATERIAL) do |entities|
          ring(entities, spec[:frame])
        end
        part(group, "glass", GLASS_MATERIAL) do |entities|
          slab(entities, spec[:glass][:corners], spec[:glass][:extrude])
        end
        group
      end

      def build_door(parent_entities, opening, spec)
        group = fixture_group(parent_entities, opening)
        part(group, "frame", FRAME_MATERIAL) do |entities|
          slab(entities, spec[:frame][:polygon], spec[:frame][:extrude])
        end
        part(group, "leaf", LEAF_MATERIAL) do |entities|
          slab(entities, spec[:leaf][:corners], spec[:leaf][:extrude])
          # The handle rect sits on the leaf's room-side face: add_face embeds
          # it there, and the pushpull grows it toward the room.
          slab(entities, spec[:handle][:corners], spec[:handle][:extrude]) if spec[:handle]
        end
        group
      end

      # -- SketchUp helpers ------------------------------------------------

      def fixture_group(parent_entities, opening)
        group = parent_entities.add_group
        group.name = opening.id
        group.set_attribute(DICTIONARY, "kind", "opening_fixture")
        group.set_attribute(DICTIONARY, "openingId", opening.id)
        group.set_attribute(DICTIONARY, "type", opening.type)
        group
      end
      private_class_method :fixture_group

      # A named, painted sub-group (frame/glass/leaf) so each part takes its
      # own material while faces keep the default material (inherit-from-group,
      # same pattern as ProxyBuilder).
      def part(fixture, name, material)
        group = fixture.entities.add_group
        group.name = name
        yield group.entities
        paint(group, material)
        group
      end
      private_class_method :part

      # Closed rectangular ring: outer face minus inner face (the erase leaves
      # the shared edges as an inner loop — same trick as OpeningCutter), then
      # extruded through the tunnel.
      def ring(entities, frame_spec)
        face = entities.add_face(to_points(frame_spec[:outer]))
        inner = entities.add_face(to_points(frame_spec[:inner]))
        inner.erase!
        pushpull_along(face, frame_spec[:extrude])
      end
      private_class_method :ring

      # One face extruded along +extrude_m+ (any coplanar ring: rect, U-frame).
      def slab(entities, corners_m, extrude_m)
        face = entities.add_face(to_points(corners_m))
        pushpull_along(face, extrude_m)
      end
      private_class_method :slab

      # pushpull with the sign resolved against the actual face normal, so the
      # solid always grows along +extrude_m+ no matter the winding (same rule
      # as SurfaceBuilder#apply_thickness).
      def pushpull_along(face, extrude_m)
        return unless face&.valid?

        distance = CoordinateConverter.meters_to_inches(VectorMath.length(extrude_m))
        return if distance.zero?

        direction = VectorMath.normalize(extrude_m)
        n = face.normal
        aligned = VectorMath.dot([n.x, n.y, n.z], direction) >= 0
        face.pushpull(aligned ? distance : -distance)
      end
      private_class_method :pushpull_along

      def to_points(corners_m)
        corners_m.map { |c| Geom::Point3d.new(*CoordinateConverter.point(c)) }
      end
      private_class_method :to_points

      def paint(group, material)
        model = Sketchup.active_model
        mat = model.materials[material[:name]] || model.materials.add(material[:name])
        mat.color = Sketchup::Color.new(*material[:color])
        mat.alpha = material[:alpha]
        group.material = mat
      rescue StandardError
        nil # visualization is best-effort; never fail the build over a material
      end
      private_class_method :paint
    end
  end
end
