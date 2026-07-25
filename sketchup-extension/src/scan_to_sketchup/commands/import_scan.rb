# frozen_string_literal: true

require_relative "../scanpkg/package_reader"
require_relative "../scanpkg/cache_manager"
require_relative "../geometry/surface_builder"
require_relative "../geometry/proxy_builder"
require_relative "../geometry/furniture_builder"
require_relative "../geometry/vector_math"
require_relative "../geometry/opening_host_resolver"
require_relative "../settings/settings"
require_relative "../logging/logger"

module ScanToSketchUp
  module Commands
    # The vertical-slice import command. It reads a .scanpkg (the bundled fixture
    # by default) and builds ONLY the main wall, floor, and second wall as native
    # SketchUp geometry inside a clear group hierarchy, in a single undoable
    # operation. Proxies / components come in later phases.
    #
    # The whole model mutation is wrapped in start_operation / commit_operation
    # so one Ctrl+Z reverts the entire import; any error aborts the operation so
    # the model is never left half-built or with an open operation.
    module ImportScan
      DICTIONARY = Geometry::SurfaceBuilder::DICTIONARY

      # Category group names (matches the documented outline). Only 00-03 are
      # populated in this slice; 04-06 arrive with proxies / measurements /
      # components.
      CATEGORY_SCAN_REFERENCE = "00 Scan Reference"
      CATEGORY_WALLS = "01 Walls"
      CATEGORY_FLOOR = "02 Floor"
      CATEGORY_CEILING = "03 Ceiling"
      CATEGORY_PROXIES = "04 Proxy Objects"
      CATEGORY_MEASUREMENTS = "05 Measurements"
      CATEGORY_PROPOSED = "06 Proposed Components"

      module_function

      # Path to the demo fixture. Prefers the copy bundled INSIDE the extension
      # (so it works when installed as an .rbz, where the repo's shared/ folder
      # does not exist); falls back to the repo fixture when running from source.
      def fixture_path
        bundled = File.expand_path("../fixtures/sample-wall-corner.scanpkg", __dir__)
        return bundled if File.file?(bundled)

        File.expand_path("../../../../shared/examples/sample-wall-corner.scanpkg", __dir__)
      end

      # Runs the import. With no +source_path+ it asks the user to pick a
      # .scanpkg (native file dialog); pass a path to import programmatically
      # (Project Browser, diagnostics, MCP). Returns the root Sketchup::Group on
      # success, or nil after showing an error / on cancel.
      # place: :interactive → build at origin, then let the user click to drop the
      # scan (PlacementTool). :origin → leave it at the origin (diagnostics / MCP).
      def run(source_path = nil, place: :interactive)
        model = Sketchup.active_model
        source_path ||= choose_file
        return nil unless source_path

        started = monotonic
        Logging::Logger.info("import start path=#{source_path.inspect}")

        package = load_package(source_path)
        return nil unless package

        model.start_operation("Import Scan Package", true)
        begin
          root = build_geometry(model, package)
          model.commit_operation
        rescue StandardError => e
          model.abort_operation
          fail_with("Error creando la geometría: #{e.message}", e)
          return nil
        end

        log_success(package, root, monotonic - started)
        if place == :interactive
          notify_summary(package, root)
          start_placement(model, root)
        end
        root
      end

      # Enters click-to-place with the just-built scan group (best-effort).
      def start_placement(model, root)
        return unless model.respond_to?(:select_tool)

        require_relative "placement_tool"
        model.select_tool(PlacementTool.new(root, "Colocar escaneo"))
      rescue StandardError => e
        Logging::Logger.warn("no se pudo iniciar la colocación: #{e.message}")
      end
      private_class_method :start_placement

      # Copies to cache and reads/validates. Returns a Package or nil (after
      # surfacing a friendly message). Never works on the live Drive file.
      def load_package(source_path)
        cached = ScanPkg::CacheManager.copy_to_cache(
          source_path, ScanPkg::CacheManager.default_cache_dir
        )
        ScanPkg::PackageReader.read(cached)
      rescue ScanPkg::PackageReader::IncompletePackageError => e
        fail_with("#{e.message}\n\nEl paquete puede estar sincronizándose. Intenta de nuevo.", e)
        nil
      rescue ScanPkg::PackageReader::InvalidPackageError => e
        fail_with("Paquete inválido: #{e.message}", e)
        nil
      rescue StandardError => e
        fail_with("No se pudo leer el paquete: #{e.message}", e)
        nil
      end
      private_class_method :load_package

      def build_geometry(model, package)
        scene = package.scene
        root = model.active_entities.add_group
        root.name = "ScanToSketchUp - #{package.project_name}"
        root.set_attribute(DICTIONARY, "scanId", package.scan_id)
        root.set_attribute(DICTIONARY, "kind", "project")
        root.set_attribute(DICTIONARY, "formatVersion", package.format_version)

        categories = create_categories(root)

        room_ref = room_reference(scene)
        openings_by_surface_id = resolve_openings(scene)

        counters = Hash.new(0)
        scene.surfaces.each do |surface|
          category = category_for(surface.type, categories)
          index = (counters[category.entityID] += 1)
          Geometry::SurfaceBuilder.build(
            category.entities, surface, package.scan_id, index, room_ref,
            openings: openings_by_surface_id[surface.id] || []
          )
        end

        # BLG-13: objects classified by RoomPlan (objects[].type since 0.1.2)
        # become generic furniture sized to the REAL detected dimensions, in
        # "06 Proposed Components". Unknown types, low confidence, or a failed
        # build fall back to the honest orange proxy box in "04 Proxy Objects".
        proxies = categories[:proxies]
        proposed = categories[:proposed]
        scene.objects.each_with_index do |proxy, i|
          if Geometry::FurnitureMath.eligible?(proxy.type, proxy.confidence)
            built = Geometry::FurnitureBuilder.build(proposed.entities, proxy, package.scan_id, i + 1)
            next if built
          end
          Geometry::ProxyBuilder.build(proxies.entities, proxy, package.scan_id, i + 1)
        end

        root
      end
      private_class_method :build_geometry

      def create_categories(root)
        {
          scan_reference: add_category(root, CATEGORY_SCAN_REFERENCE),
          walls: add_category(root, CATEGORY_WALLS),
          floor: add_category(root, CATEGORY_FLOOR),
          ceiling: add_category(root, CATEGORY_CEILING),
          proxies: add_category(root, CATEGORY_PROXIES),
          measurements: add_category(root, CATEGORY_MEASUREMENTS),
          proposed: add_category(root, CATEGORY_PROPOSED)
        }
      end
      private_class_method :create_categories

      def add_category(root, name)
        group = root.entities.add_group
        group.name = name
        group.set_attribute(DICTIONARY, "kind", "category")
        group
      end
      private_class_method :add_category

      # A point known to be inside the room, used to orient wall thickness away
      # from the living space. Prefer the floor center; otherwise the centroid of
      # all surface centers. Returns nil when there are no surfaces (thickness
      # then falls back to +normal).
      def room_reference(scene)
        floor = scene.surfaces.find { |s| s.type == "floor" }
        return surface_center(floor) if floor

        centers = scene.surfaces.map { |s| surface_center(s) }
        return nil if centers.empty?

        sum = centers.reduce([0.0, 0.0, 0.0]) { |acc, c| Geometry::VectorMath.add(acc, c) }
        Geometry::VectorMath.scale(sum, 1.0 / centers.length)
      end
      private_class_method :room_reference

      # Resolves each opening's host wall (id match, else geometric fallback,
      # see Geometry::OpeningHostResolver) and groups them by host surface id
      # so SurfaceBuilder.build only ever sees the openings for its own
      # surface. An opening whose host cannot be resolved is logged and
      # dropped HERE -- it never reaches SurfaceBuilder, so a bad opening can
      # never abort the import (see the start_operation/rescue in .run).
      def resolve_openings(scene)
        grouped = Hash.new { |h, k| h[k] = [] }
        scene.openings.each do |opening|
          host = Geometry::OpeningHostResolver.resolve(opening, scene.surfaces)
          if host.nil?
            Logging::Logger.warn(
              "opening #{opening.id}: sin pared host resoluble " \
              "(hostSurfaceId=#{opening.host_surface_id.inspect}); se omite"
            )
            next
          end
          grouped[host.id] << opening
        end
        grouped
      end
      private_class_method :resolve_openings

      def surface_center(surface)
        u = Geometry::VectorMath.scale(Geometry::VectorMath.normalize(surface.u_axis), surface.width_m / 2.0)
        v = Geometry::VectorMath.scale(Geometry::VectorMath.normalize(surface.v_axis), surface.height_m / 2.0)
        Geometry::VectorMath.add(Geometry::VectorMath.add(surface.origin_m, u), v)
      end
      private_class_method :surface_center

      def category_for(surface_type, categories)
        case surface_type
        when "floor" then categories[:floor]
        when "ceiling" then categories[:ceiling]
        else categories[:walls] # wall / surface / anything else
        end
      end
      private_class_method :category_for

      def log_success(package, root, duration_s)
        Logging::Logger.event(
          :info, "import ok",
          scanId: package.scan_id,
          formatVersion: package.format_version,
          surfaces: package.scene.surfaces.length,
          proxies: package.scene.objects.length,
          durationS: duration_s.round(3),
          root: root.name
        )
        package.warnings.each { |w| Logging::Logger.warn("import warning: #{w}") }
      end
      private_class_method :log_success

      def notify_summary(package, _root)
        return unless defined?(::UI)

        surfaces = package.scene.surfaces
        lines = surfaces.map { |s| "  - #{s.id} (#{s.type}) #{s.width_m} x #{s.height_m} m" }
        warn_line = package.warnings.empty? ? "" : "\n\nAdvertencias:\n  - #{package.warnings.join("\n  - ")}"
        ::UI.messagebox(
          "Importado: #{package.project_name}\n" \
          "Superficies (#{surfaces.length}):\n#{lines.join("\n")}#{warn_line}"
        )
      end
      private_class_method :notify_summary

      def fail_with(message, error)
        Logging::Logger.error("#{message} :: #{error.class}: #{error.message}")
        ::UI.messagebox(message) if defined?(::UI)
      end
      private_class_method :fail_with

      # Opens a native file picker for a .scanpkg, defaulting to the configured
      # input folder (or the bundled demo fixture when nothing is configured).
      # Returns the chosen path, or nil on cancel / when no UI is available.
      def choose_file
        return fixture_path unless defined?(::UI) && ::UI.respond_to?(:openpanel)

        start_dir = Settings.input_folder || File.dirname(fixture_path)
        chosen = ::UI.openpanel("Selecciona un paquete .scanpkg", start_dir, "ScanPkg|*.scanpkg||")
        return nil if chosen.nil? # user cancelled

        chosen
      end
      private_class_method :choose_file

      # Monotonic seconds for duration; falls back to 0 if unavailable.
      def monotonic
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      rescue StandardError
        0.0
      end
      private_class_method :monotonic
    end
  end
end
