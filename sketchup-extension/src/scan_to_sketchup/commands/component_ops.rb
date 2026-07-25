# frozen_string_literal: true

require_relative "import_scan"
require_relative "../components/library"
require_relative "../components/cloud_component_cache"
require_relative "../components/placement_engine"
require_relative "../components/compatibility_checker"
require_relative "../geometry/coordinate_converter"
require_relative "../settings/settings"
require_relative "../logging/logger"

module ScanToSketchUp
  module Commands
    # Deterministic internal API for placing real components and replacing
    # proxies. A future MCP bridge will call THESE methods (never arbitrary
    # Ruby): the agent decides intent, this engine validates and executes the
    # geometry. Each op is a single undoable operation; on error it aborts and
    # returns a structured { "ok" => false, "error" => ... } response.
    module ComponentOps
      DICTIONARY = "ScanToSketchUp"

      module_function

      # Click-to-place insertion from the palette: starts SketchUp's interactive
      # placement tool so the user drops the component where they want.
      def insert(component_id)
        component, index = lookup(component_id)
        return error("componente no encontrado: #{component_id}") unless component

        ensure_skp_available(component, index)
        Components::PlacementEngine.place_interactive(component, index)
        ok("placing" => component_id)
      rescue StandardError => e
        error("no se pudo iniciar la colocación: #{e.message}")
      end

      # Inserts +component_id+ at +position_m+ (scan meters frame) associated with
      # +target_surface_id+ (used to pick the project root / for logging).
      def place_component(component_id, target_surface_id, position_m)
        model = Sketchup.active_model
        component, index = lookup(component_id)
        return error("componente no encontrado: #{component_id}") unless component

        begin
          ensure_skp_available(component, index)
        rescue StandardError => e
          return error("no se pudo descargar el componente: #{e.message}")
        end

        position_m ||= [0.0, 0.0, 0.0]
        root = project_root_for_surface(model, target_surface_id) || any_project_root(model)
        return error("no hay un proyecto importado en el modelo") unless root

        model.start_operation("Place Component", true)
        begin
          host = proposed_group(root)
          world_pose = Geom::Transformation.translation(
            Geom::Point3d.new(*Geometry::CoordinateConverter.point(position_m))
          )
          local = to_host_local(model, host, world_pose)
          instance = Components::PlacementEngine.instantiate(host.entities, component, local, index)
          model.commit_operation
          Logging::Logger.event(:info, "place_component", componentId: component_id,
                                                          surface: target_surface_id, at: position_m)
          ok("instance" => instance.name)
        rescue StandardError => e
          model.abort_operation
          error("no se pudo colocar el componente: #{e.message}")
        end
      end

      # Replaces the currently-selected proxy with +component_id+: compares
      # dimensions, inserts the real component aligned by mountType, and HIDES the
      # proxy (never deletes it). Returns the comparison for the UI.
      def replace_selected_proxy(component_id)
        model = Sketchup.active_model
        proxy = selected_proxy(model)
        return error("selecciona un proxy en el modelo primero") unless proxy

        replace_proxy(proxy.get_attribute(DICTIONARY, "proxyId"), component_id)
      end

      # Deterministic form used by the MCP-facing API: replace the proxy with the
      # given id.
      def replace_proxy(proxy_id, component_id)
        model = Sketchup.active_model
        component, index = lookup(component_id)
        return error("componente no encontrado: #{component_id}") unless component

        proxy = find_proxy(model, proxy_id)
        return error("proxy no encontrado: #{proxy_id}") unless proxy

        begin
          ensure_skp_available(component, index)
        rescue StandardError => e
          return error("no se pudo descargar el componente: #{e.message}")
        end

        # dimensionsM may be missing on hand-authored proxies; skip the
        # comparison gracefully instead of crashing.
        proxy_dims = proxy.get_attribute(DICTIONARY, "dimensionsM")
        comparison = proxy_dims && Components::CompatibilityChecker.compare(
          component.dims_m, proxy_dims, Settings.dimension_tolerance_m
        )

        root = project_root_containing(model, proxy)
        model.start_operation("Replace Proxy", true)
        begin
          host = proposed_group(root)
          world_pose = alignment_world_transform(model, component, proxy, proxy_dims)
          local = to_host_local(model, host, world_pose)
          Components::PlacementEngine.instantiate(host.entities, component, local, index)
          proxy.hidden = true # hide, never delete
          model.commit_operation
          Logging::Logger.event(:info, "replace_proxy", proxyId: proxy_id, componentId: component_id,
                                                        withinTolerance: (comparison ? comparison.within_tolerance : nil))
          ok("replaced" => proxy_id,
             "comparison" => (comparison ? Components::CompatibilityChecker.to_h(comparison) : nil))
        rescue StandardError => e
          model.abort_operation
          error("no se pudo reemplazar el proxy: #{e.message}")
        end
      end

      # --- alignment ------------------------------------------------------------

      # Builds the placement transform in WORLD coordinates from the proxy's
      # world placement and the component's mountType. +dims+ (dimensionsM) lets
      # us offset to the correct anchor; nil dims -> no offset. The caller
      # converts this to the host group's local frame before instancing.
      def alignment_world_transform(model, component, proxy, dims)
        t = world_transformation(model, proxy) || proxy.transformation
        center = t.origin
        dims ||= [0, 0, 0]
        half_z = Geometry::CoordinateConverter.meters_to_inches(dims[2].to_f / 2.0)
        half_y = Geometry::CoordinateConverter.meters_to_inches(dims[1].to_f / 2.0)

        case component.mount_type
        when "floor"
          # Rest the base on the floor, keep world-horizontal orientation.
          Geom::Transformation.translation(center + Geom::Vector3d.new(0, 0, -half_z))
        when "ceiling"
          Geom::Transformation.translation(center + Geom::Vector3d.new(0, 0, half_z))
        when "wall"
          # Back face against the wall: anchor at the -Y side of the proxy, keep
          # the proxy's orientation so depth points outward (+Y).
          back = center + scaled(t.yaxis, -half_y)
          Geom::Transformation.axes(back, t.xaxis, t.yaxis, t.zaxis)
        else # free: sit at the proxy center with the proxy's orientation
          Geom::Transformation.axes(center, t.xaxis, t.yaxis, t.zaxis)
        end
      end
      private_class_method :alignment_world_transform

      # Cumulative world transform of a nested group, composed from the model
      # root down the containing-group chain (root * category * ... * target).
      # A group's own #transformation is only relative to its parent, so this is
      # needed to place things correctly even if the imported project is moved or
      # rotated. Returns nil if +target+ is not found.
      def world_transformation(model, target)
        find_world(model.entities, Geom::Transformation.new, target)
      end
      private_class_method :world_transformation

      def find_world(entities, acc, target)
        entities.grep(Sketchup::Group).each do |g|
          here = acc * g.transformation
          return here if g == target

          found = find_world(g.entities, here, target)
          return found if found
        end
        nil
      end
      private_class_method :find_world

      # Expresses a world-space transform in +host+'s local frame, so an instance
      # added to host.entities lands at the intended world pose.
      def to_host_local(model, host, world_transform)
        hw = world_transformation(model, host)
        hw ? hw.inverse * world_transform : world_transform
      rescue StandardError
        world_transform
      end
      private_class_method :to_host_local

      def scaled(vector, length)
        v = vector.clone
        v.length = length
        v
      rescue StandardError
        Geom::Vector3d.new(0, 0, 0)
      end
      private_class_method :scaled

      # --- lookups --------------------------------------------------------------

      # Finds +component_id+ across the signed-in user's cloud cache index and
      # the local library, in that order. Returns [ComponentDef, index_path] so
      # the caller resolves relative .skp/thumb paths against the RIGHT index —
      # cloud components do not exist in the local index.
      def lookup(component_id)
        index_paths.each do |index|
          next unless index && File.file?(index)

          components = Components::Library.load(index)
          component = Components::Library.find(components, component_id)
          return [component, index] if component
        end
        [nil, nil]
      end
      private_class_method :lookup

      def index_paths
        list = []
        if (dir = Components::CloudComponentCache.current_cache_dir)
          list << Components::CloudComponentCache.index_path(dir)
        end
        list << Components::Library.effective_index_path(Settings.components_folder)
        list
      end
      private_class_method :index_paths

      # With metadata-only sync the .skp of a cloud component may not be on disk
      # yet; download just that one before placement. Without this,
      # PlacementEngine.definition_for silently falls back to a primitive box.
      def ensure_skp_available(component, index)
        return if component.file.to_s.empty?

        dir = Components::CloudComponentCache.current_cache_dir
        return unless dir && index == Components::CloudComponentCache.index_path(dir)

        require_relative "../cloud/client"
        Components::CloudComponentCache.ensure_skp(Cloud::Client.new, dir, component.component_id)
      end
      private_class_method :ensure_skp_available

      def selected_proxy(model)
        model.selection.grep(Sketchup::Group).find do |g|
          g.get_attribute(DICTIONARY, "kind") == "proxy"
        end
      end
      private_class_method :selected_proxy

      def find_proxy(model, proxy_id)
        all_groups(model.entities).find do |g|
          g.get_attribute(DICTIONARY, "kind") == "proxy" &&
            g.get_attribute(DICTIONARY, "proxyId") == proxy_id
        end
      end
      private_class_method :find_proxy

      def project_root_for_surface(model, surface_id)
        return nil unless surface_id

        surface = all_groups(model.entities).find do |g|
          g.get_attribute(DICTIONARY, "surfaceId") == surface_id
        end
        surface ? project_root_containing(model, surface) : nil
      end
      private_class_method :project_root_for_surface

      def any_project_root(model)
        all_groups(model.entities).find { |g| g.get_attribute(DICTIONARY, "kind") == "project" }
      end
      private_class_method :any_project_root

      # Finds the project root (kind=project) that shares the scanId of +group+.
      def project_root_containing(model, group)
        scan_id = group.get_attribute(DICTIONARY, "scanId")
        all_groups(model.entities).find do |g|
          g.get_attribute(DICTIONARY, "kind") == "project" &&
            g.get_attribute(DICTIONARY, "scanId") == scan_id
        end || any_project_root(model)
      end
      private_class_method :project_root_containing

      def proposed_group(root)
        existing = root.entities.grep(Sketchup::Group).find do |g|
          g.name == ImportScan::CATEGORY_PROPOSED
        end
        return existing if existing

        group = root.entities.add_group
        group.name = ImportScan::CATEGORY_PROPOSED
        group.set_attribute(DICTIONARY, "kind", "category")
        group
      end
      private_class_method :proposed_group

      def all_groups(entities)
        groups = []
        entities.grep(Sketchup::Group).each do |g|
          groups << g
          groups.concat(all_groups(g.entities))
        end
        groups
      end
      private_class_method :all_groups

      def ok(fields = {})
        { "ok" => true }.merge(fields)
      end
      private_class_method :ok

      def error(message)
        Logging::Logger.warn("component op error: #{message}")
        { "ok" => false, "error" => message }
      end
      private_class_method :error
    end
  end
end
