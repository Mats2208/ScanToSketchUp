# frozen_string_literal: true

require_relative "import_scan"
require_relative "../scanpkg/cache_manager"
require_relative "../scanpkg/zip_reader"
require_relative "../scanpkg/ply_parser"
require_relative "../geometry/mesh_importer"
require_relative "../logging/logger"

module ScanToSketchUp
  module Commands
    # Imports the coarse reference mesh (reference_mesh.ply) from a package. The
    # mesh is a visual aid, so this is a separate, explicit command — the main
    # import (walls/floor/proxies) never pulls it in automatically.
    module MeshCommands
      module_function

      # Imports the reference mesh from +source_path+ (defaults to the bundled
      # fixture) into a single group, in one undoable operation.
      def import_reference(source_path = ImportScan.fixture_path, place: :interactive)
        model = Sketchup.active_model
        mesh = read_mesh(source_path)
        return unless mesh

        model.start_operation("Import Reference Mesh", true)
        begin
          group = Geometry::MeshImporter.build(model.active_entities, mesh)
          model.commit_operation
          Logging::Logger.info("reference mesh imported vertices=#{mesh.vertex_count} faces=#{mesh.face_count}")
        rescue StandardError => e
          model.abort_operation
          fail_with("No se pudo importar la malla: #{e.message}")
          return
        end

        if place == :interactive && model.respond_to?(:select_tool)
          require_relative "placement_tool"
          model.select_tool(PlacementTool.new(group, "Colocar malla"))
        end
        group
      end

      def read_mesh(source_path)
        cached = ScanPkg::CacheManager.copy_to_cache(source_path, ScanPkg::CacheManager.default_cache_dir)
        ply = ScanPkg::ZipReader.open(cached) { |z| z.read("reference_mesh.ply") }
        ScanPkg::PlyParser.parse(ply)
      rescue StandardError => e
        fail_with("No se pudo leer la malla de referencia: #{e.message}")
        nil
      end
      private_class_method :read_mesh

      def fail_with(message)
        Logging::Logger.error(message)
        ::UI.messagebox(message) if defined?(::UI)
      end
      private_class_method :fail_with
    end
  end
end
