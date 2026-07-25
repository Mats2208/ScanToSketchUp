# frozen_string_literal: true

require_relative "library"
require_relative "../geometry/coordinate_converter"

module ScanToSketchUp
  module Components
    # Builds/loads a component definition and instantiates it in the model. This
    # is the SketchUp half of the component library. Hybrid: if the component's
    # .skp file exists it is loaded as-is (real company model, original size);
    # otherwise a primitive (box/cylinder) is generated from the metadata so the
    # demo still works end to end.
    #
    # Rules: never non-uniform scale; keep the model's real dimensions. The local
    # origin of the generated definition follows +originConvention+ so it anchors
    # correctly for its mountType.
    module PlacementEngine
      DICTIONARY = "ScanToSketchUp"

      module_function

      # Returns a Sketchup::ComponentDefinition for +component+, loading the .skp
      # when present or generating a primitive otherwise.
      def definition_for(component, index_path = Library.default_index_path)
        model = Sketchup.active_model
        path = Library.skp_path(component, index_path)
        if path && File.file?(path)
          model.definitions.load(path)
        else
          generate_primitive(model, component)
        end
      end

      # Starts SketchUp's interactive placement tool for +component+: the piece
      # follows the cursor and the user clicks to drop it (the closest thing to
      # drag-and-drop from the palette). Returns the loaded definition.
      def place_interactive(component, index_path = Library.default_index_path)
        model = Sketchup.active_model
        definition = definition_for(component, index_path)
        model.place_component(definition, false)
        definition
      end

      # Instantiates +component+ at +transformation+ inside +entities+ and tags it
      # with its componentId. Returns the Sketchup::ComponentInstance.
      def instantiate(entities, component, transformation, index_path = Library.default_index_path)
        definition = definition_for(component, index_path)
        instance = entities.add_instance(definition, transformation)
        instance.name = component.component_id
        instance.set_attribute(DICTIONARY, "componentId", component.component_id)
        instance.set_attribute(DICTIONARY, "kind", "component")
        instance.set_attribute(DICTIONARY, "mountType", component.mount_type)
        instance
      end

      # Generates a primitive definition whose local origin matches the
      # component's originConvention (so the instance anchors correctly).
      def generate_primitive(model, component)
        name = "#{component.component_id}_primitive"
        existing = model.definitions[name]
        return existing if existing

        definition = model.definitions.add(name)
        shape = component.primitive && component.primitive["shape"]
        case shape
        when "cylinder"
          build_cylinder(definition, component)
        else
          build_box(definition, component)
        end
        definition
      end
      private_class_method :generate_primitive

      def build_box(definition, component)
        w = m(component.width_m)
        d = m(component.depth_m)
        h = m(component.height_m)
        x0, x1, y0, y1, z0, z1 = local_extents(component, w, d, h)
        pts = [
          Geom::Point3d.new(x0, y0, z0),
          Geom::Point3d.new(x1, y0, z0),
          Geom::Point3d.new(x1, y1, z0),
          Geom::Point3d.new(x0, y1, z0)
        ]
        face = definition.entities.add_face(pts)
        face.reverse! if face.normal.z < 0
        face.pushpull(z1 - z0)
      end
      private_class_method :build_box

      def build_cylinder(definition, component)
        diameter = (component.primitive["diameterM"] || [component.width_m, component.depth_m].max)
        radius = m(diameter / 2.0)
        h = m(component.height_m)
        _, _, _, _, z0, z1 = local_extents(component, m(component.width_m), m(component.depth_m), h)
        center = Geom::Point3d.new(0, 0, z0)
        circle = definition.entities.add_circle(center, Geom::Vector3d.new(0, 0, 1), radius, 32)
        face = definition.entities.add_face(circle)
        face.reverse! if face.normal.z < 0
        face.pushpull(z1 - z0)
      end
      private_class_method :build_cylinder

      # Local bounding extents in inches for the given originConvention.
      def local_extents(component, w, d, h)
        case component.origin_convention
        when "bottom-center"
          [-w / 2.0, w / 2.0, -d / 2.0, d / 2.0, 0.0, h]
        when "back-center"
          [-w / 2.0, w / 2.0, 0.0, d, 0.0, h]
        else # center
          [-w / 2.0, w / 2.0, -d / 2.0, d / 2.0, -h / 2.0, h / 2.0]
        end
      end
      private_class_method :local_extents

      def m(meters)
        Geometry::CoordinateConverter.meters_to_inches(meters)
      end
      private_class_method :m
    end
  end
end
