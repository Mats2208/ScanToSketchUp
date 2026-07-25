# frozen_string_literal: true

require_relative "import_scan"
require_relative "../scanpkg/package_reader"
require_relative "../scanpkg/cache_manager"
require_relative "../geometry/coordinate_converter"

module ScanToSketchUp
  module Commands
    # In-SketchUp self-check: imports the bundled fixture and verifies that the
    # geometry created in the model matches the fixture dimensions (within
    # tolerance), then reports pass/fail. This is the runtime counterpart to the
    # pure-Ruby unit tests — it exercises the actual SketchUp geometry path.
    module Diagnostics
      TOLERANCE_M = 1e-3

      module_function

      def run
        source = ImportScan.fixture_path
        scene = read_expected(source)
        return unless scene

        root = ImportScan.run(source, place: :origin)
        return report_failure(["La importación no produjo geometría."]) unless root

        failures = verify(root, scene)
        if failures.empty?
          report_success(scene)
        else
          report_failure(failures)
        end
      end

      def read_expected(source)
        cached = ScanPkg::CacheManager.copy_to_cache(source, ScanPkg::CacheManager.default_cache_dir)
        ScanPkg::PackageReader.read(cached).scene
      rescue StandardError => e
        report_failure(["No se pudo leer el fixture: #{e.message}"])
        nil
      end
      private_class_method :read_expected

      # Walks the built hierarchy and compares each surface / proxy group's
      # bounding box (converted back to meters) against the fixture's stated
      # extents. Extents are compared as sorted sets so orientation does not
      # matter for the check.
      def verify(root, scene)
        failures = []

        surfaces = groups_by(root, "surfaceId")
        scene.surfaces.each do |surface|
          group = surfaces[surface.id]
          unless group
            failures << "Falta la superficie #{surface.id} en el modelo."
            next
          end
          want = [surface.width_m, surface.height_m, surface.thickness_m]
          check_extents(surface.id, group, want, failures)
        end

        proxies = groups_by(root, "proxyId")
        scene.objects.each do |proxy|
          group = proxies[proxy.id]
          unless group
            failures << "Falta el proxy #{proxy.id} en el modelo."
            next
          end
          check_extents(proxy.id, group, proxy.dimensions_m, failures)
        end

        failures
      end
      private_class_method :verify

      def check_extents(id, group, want_extents, failures)
        got = bounds_extents_m(group).sort
        want = want_extents.sort
        got.zip(want).each_with_index do |(g, w), i|
          next if (g - w).abs <= TOLERANCE_M

          failures << "#{id}: extent[#{i}] esperado #{w} m, obtenido #{g.round(4)} m"
        end
      end
      private_class_method :check_extents

      def groups_by(root, attribute)
        dict = Geometry::SurfaceBuilder::DICTIONARY
        result = {}
        collect_groups(root.entities).each do |g|
          id = g.get_attribute(dict, attribute)
          result[id] = g if id
        end
        result
      end
      private_class_method :groups_by

      def collect_groups(entities)
        groups = []
        entities.each do |e|
          next unless e.is_a?(Sketchup::Group)

          groups << e
          groups.concat(collect_groups(e.entities))
        end
        groups
      end
      private_class_method :collect_groups

      def bounds_extents_m(group)
        b = group.bounds
        [
          Geometry::CoordinateConverter.inches_to_meters(b.width.to_f),
          Geometry::CoordinateConverter.inches_to_meters(b.height.to_f),
          Geometry::CoordinateConverter.inches_to_meters(b.depth.to_f)
        ]
      end
      private_class_method :bounds_extents_m

      def report_success(scene)
        surf_lines = scene.surfaces.map do |s|
          "  OK  #{s.id}: #{s.width_m} x #{s.height_m} x #{s.thickness_m} m"
        end
        proxy_lines = scene.objects.map do |o|
          "  OK  #{o.id}: #{o.dimensions_m.join(' x ')} m"
        end
        msg = "Diagnóstico OK — #{scene.surfaces.length} superficies y " \
              "#{scene.objects.length} proxies verificados:\n" \
              "#{(surf_lines + proxy_lines).join("\n")}"
        Logging::Logger.info("diagnostics pass surfaces=#{scene.surfaces.length} proxies=#{scene.objects.length}")
        puts(msg)
        ::UI.messagebox(msg) if defined?(::UI)
      end
      private_class_method :report_success

      def report_failure(failures)
        msg = "Diagnóstico FALLÓ:\n  - #{failures.join("\n  - ")}"
        Logging::Logger.error("diagnostics fail: #{failures.join(' | ')}")
        puts(msg)
        ::UI.messagebox(msg) if defined?(::UI)
      end
      private_class_method :report_failure
    end
  end
end
