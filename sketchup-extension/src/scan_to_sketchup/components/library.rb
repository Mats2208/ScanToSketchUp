# frozen_string_literal: true

require "json"
require "base64"
require "fileutils"
require "tmpdir"
require_relative "metadata_reader"

module ScanToSketchUp
  module Components
    # Loads the component library index (components/index.json) into ComponentDef
    # objects and provides search/filter. Pure Ruby (JSON + filesystem, no
    # SketchUp), so it is testable against the bundled index.
    module Library
      class Error < StandardError; end

      module_function

      # Absolute path to the bundled components/index.json. The components/ folder
      # sits at the extension root, but that root is one level shallower when the
      # extension is installed as an .rbz (Plugins/) than when it runs from the
      # repo (sketchup-extension/src/..). Try both and return the first that
      # exists so it resolves in either context.
      def default_index_path
        candidates = [
          File.expand_path("../../../components/index.json", __dir__), # repo: sketchup-extension/components
          File.expand_path("../../components/index.json", __dir__)     # installed .rbz: Plugins/components
        ]
        candidates.find { |p| File.file?(p) } || candidates.first
      end

      # Writable per-user library where "Add Selection to Library" saves .skp
      # files, thumbnails and index.json (the bundled components/ is read-only
      # once installed). Windows: %APPDATA%\ScanToSketchUp\components.
      def user_components_dir
        base = ENV["APPDATA"] || ENV["TMPDIR"] || Dir.tmpdir
        File.join(base, "ScanToSketchUp", "components")
      end

      # Chooses which index.json to load: an explicit folder (from Settings) that
      # has one, else the per-user library, else the bundled demo. This lets the
      # palette show the user's real components once they've added any, and the
      # demo primitives before that.
      def effective_index_path(explicit_folder = nil)
        candidates = []
        candidates << File.join(explicit_folder, "index.json") if explicit_folder && !explicit_folder.to_s.empty?
        candidates << File.join(user_components_dir, "index.json")
        candidates << default_index_path
        candidates.find { |p| File.file?(p) } || default_index_path
      end

      # The directory that contains a given index.json (where relative .skp file
      # paths are resolved from).
      def index_dir(index_path = default_index_path)
        File.dirname(index_path)
      end

      # Loads +index_path+ and returns Array<ComponentDef>. Raises on a missing /
      # malformed index. A single malformed ENTRY is skipped (logged), never
      # fatal — one bad component must not take down the whole library.
      def load(index_path = default_index_path)
        raise Error, "no existe el índice de componentes: #{index_path}" unless File.file?(index_path)

        data = JSON.parse(File.read(index_path))
        entries = data.is_a?(Hash) ? data["components"] : data
        raise Error, "índice inválido: falta 'components'" unless entries.is_a?(Array)

        entries.filter_map do |e|
          MetadataReader.parse(e)
        rescue MetadataReader::ParseError => err
          Logging::Logger.warn("componente inválido en el índice, se omite: #{err.message}") if defined?(Logging::Logger)
          nil
        end
      rescue JSON::ParserError => e
        raise Error, "índice no es JSON válido: #{e.message}"
      end

      # Finds a component by id, or nil.
      def find(components, component_id)
        components.find { |c| c.component_id == component_id }
      end

      # Filters by free-text +query+ (matches id or name, case-insensitive) and
      # exact +category+. Blank filters are ignored.
      def filter(components, query: nil, category: nil)
        result = components
        if category && !category.to_s.empty?
          result = result.select { |c| c.category == category }
        end
        if query && !query.to_s.empty?
          q = query.to_s.downcase
          result = result.select do |c|
            c.component_id.downcase.include?(q) || c.name.downcase.include?(q)
          end
        end
        result
      end

      # Absolute .skp path for a component, or nil when it declares no file.
      def skp_path(component, index_path = default_index_path)
        return nil if component.file.nil? || component.file.to_s.empty?

        File.expand_path(component.file, index_dir(index_path))
      end

      # Absolute path to a component's thumbnail image, or nil when it has none.
      def thumb_path(component, index_path = default_index_path)
        return nil if component.thumb.nil? || component.thumb.to_s.empty?

        File.expand_path(component.thumb, index_dir(index_path))
      end

      # Removes a component from a user-writable index: the entry + its .skp
      # and thumbnail (paths resolved relative to the index's directory).
      # SAFETY: refuses to touch default_index_path (the read-only demo
      # library bundled with the .rbz) — callers must resolve to a
      # user-writable index first (see effective_index_path).
      def remove_entry(index_path, component_id)
        if File.expand_path(index_path) == File.expand_path(default_index_path)
          raise Error, "no se puede borrar del índice de demostración (solo lectura)"
        end

        data = File.file?(index_path) ? JSON.parse(File.read(index_path)) : {}
        # Same parsing as .load: a bare-Array index is a supported legacy
        # format. Treating it as empty here would silently wipe the whole
        # local library on the next write below.
        entries = data.is_a?(Hash) ? (data["components"] || []) : Array(data)
        entry = entries.find { |e| e["componentId"] == component_id }
        remaining = entries.reject { |e| e["componentId"] == component_id }
        File.write(index_path, JSON.pretty_generate("formatVersion" => "1.0.0", "components" => remaining))
        return unless entry

        dir = index_dir(index_path)
        %w[file thumb].each do |key|
          rel = entry[key]
          FileUtils.rm_f(File.expand_path(rel, dir)) unless rel.to_s.empty?
        end
        clear_thumb_cache!
      end

      # A data: URI for the component's thumbnail (so the HtmlDialog can show it
      # without file:// access), or nil if there is no thumbnail on disk.
      # Memoized per (path, mtime): listing the library re-encodes nothing unless
      # the PNG actually changed — base64 of every thumb on every render was a
      # main-thread cost that froze the palette.
      THUMB_CACHE_MAX = 500

      def thumb_data_uri(component, index_path = default_index_path)
        path = thumb_path(component, index_path)
        return nil unless path && File.file?(path)

        mtime = File.mtime(path)
        @thumb_cache ||= {}
        cached = @thumb_cache[path]
        return cached[1] if cached && cached[0] == mtime

        uri = "data:image/png;base64,#{Base64.strict_encode64(File.binread(path))}"
        @thumb_cache.clear if @thumb_cache.size >= THUMB_CACHE_MAX
        @thumb_cache[path] = [mtime, uri]
        uri
      rescue StandardError
        nil
      end

      def clear_thumb_cache!
        @thumb_cache = {}
      end
    end
  end
end
