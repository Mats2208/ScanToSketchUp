# frozen_string_literal: true

require "json"
require "digest"
require "fileutils"

require_relative "zip_reader"
require_relative "manifest_validator"
require_relative "scene_parser"
require_relative "cache_manager"

module ScanToSketchUp
  module ScanPkg
    # Reads and validates a .scanpkg from disk into an in-memory Package, without
    # touching the SketchUp model. This is the deterministic pipeline the
    # importer (and a future MCP bridge) call. Pure Ruby, so it is testable
    # against the real fixtures.
    #
    # It expects to be given a path to a *cached copy* (see CacheManager) — never
    # the live Drive file. Failures that look like "still syncing" (can't open as
    # ZIP, missing member, CRC mismatch, empty file) surface as
    # IncompletePackageError with a user-facing message; a well-formed package
    # that violates the contract surfaces as InvalidPackageError.
    module PackageReader
      REQUIRED_MEMBERS = %w[manifest.json scene.json measurements.json reference_mesh.ply].freeze

      SYNCING_MESSAGE = "Sincronizando o archivo incompleto"

      class Error < StandardError; end
      # Looks like an incomplete / mid-sync file — the user can retry.
      class IncompletePackageError < Error; end
      # Opened fine but violates the frozen 0.1.0 contract — retrying won't help.
      class InvalidPackageError < Error; end

      # Fully parsed, validated package.
      Package = Struct.new(
        :path, :manifest, :scene, :warnings,
        keyword_init: true
      ) do
        def scan_id
          manifest["scanId"]
        end

        def project_name
          manifest["projectName"]
        end

        def format_version
          manifest["formatVersion"]
        end
      end

      module_function

      # Reads +path+ (a cached .scanpkg). When a "<path>.sha256" sidecar exists it
      # is verified first (advisory: absence is fine). Returns a Package or raises
      # a typed error.
      def read(path)
        pre_flight(path)
        verify_sidecar(path)

        reader =
          begin
            ZipReader.open(path)
          rescue ZipReader::Error => e
            raise IncompletePackageError, "#{SYNCING_MESSAGE} (#{e.message})"
          end

        require_members(reader)

        manifest = read_json(reader, "manifest.json")
        result = ManifestValidator.validate(manifest)
        unless result.ok?
          raise InvalidPackageError, "manifest inválido: #{result.errors.join('; ')}"
        end

        scene_hash = read_json(reader, "scene.json")
        scene =
          begin
            SceneParser.parse(scene_hash)
          rescue SceneParser::ParseError => e
            raise InvalidPackageError, "scene.json inválido: #{e.message}"
          end

        Package.new(
          path: path,
          manifest: manifest,
          scene: scene,
          warnings: result.warnings + scene.warnings
        )
      end

      # Lightweight status for the project browser: :ready, :invalid or :syncing.
      # Read-only (never writes / extracts); a full read that raises a sync error
      # maps to :syncing, a contract violation to :invalid. Used to badge the
      # list without importing.
      #
      # Memoized per (path, mtime, size) — the project browser calls this for
      # every local .scanpkg on every refresh, and each call was a full
      # unzip+parse of the package with no caching (unlike PreviewExtractor,
      # which already does this), adding real latency to every "Escaneos" load.
      #
      # Only :ready is cached, never :syncing/:invalid. This folder can be a
      # live Google Drive sync target (see the module doc above) — a file
      # mid-sync could plausibly present the same (mtime, size) tuple across
      # two different partial states (coarse filesystem mtime resolution).
      # Caching a negative result would then wedge the badge at "syncing"
      # forever, with no way for the user to recover short of restarting
      # SketchUp. A finished, valid package is a stable end state, so caching
      # only :ready is both safe and where the actual perf win is (most local
      # .scanpkg in a folder are already fully synced).
      STATUS_CACHE_MAX = 500

      def status(path)
        stat = File.stat(path)
        key = [stat.mtime.to_f, stat.size]
        @status_cache ||= load_status_cache
        cached = @status_cache[path]
        return cached[1] if cached && cached[0] == key

        result = status_uncached(path)
        if result == :ready
          @status_cache.clear if @status_cache.size >= STATUS_CACHE_MAX
          @status_cache[path] = [key, result]
          persist_status_cache
        end
        result
      rescue StandardError
        :syncing # File.stat failed (deleted between the Dir.glob and here, etc.)
      end

      def clear_status_cache!
        @status_cache = {}
        FileUtils.rm_f(status_cache_file)
      rescue StandardError
        nil
      end

      # Where the :ready memo survives across SketchUp sessions. Without this
      # the cache was per-session, so the FIRST "Escaneos" load of every
      # session re-validated (sha256 + unzip + parse) every local .scanpkg on
      # the UI thread — the "se cuelga al abrir por primera vez" Mateo hit.
      # Same safety rule as the in-memory memo: only :ready is ever persisted,
      # and a (mtime, size) mismatch falls through to a real re-read.
      def status_cache_file
        @status_cache_file ||= File.join(CacheManager.default_cache_dir, "status-cache.json")
      end

      # Test seam: point the persistent cache at a temp file.
      def status_cache_file=(path)
        @status_cache_file = path
        @status_cache = nil
      end

      def load_status_cache
        entries = JSON.parse(File.read(status_cache_file))["entries"] || {}
        loaded = {}
        entries.each do |path, (mtime, size)|
          loaded[path] = [[mtime.to_f, size.to_i], :ready]
        end
        loaded
      rescue StandardError
        {} # missing or corrupt cache file: start cold, never fail
      end
      private_class_method :load_status_cache

      def persist_status_cache
        entries = {}
        @status_cache.each { |path, (key, st)| entries[path] = key if st == :ready }
        FileUtils.mkdir_p(File.dirname(status_cache_file))
        File.write(status_cache_file, JSON.generate("version" => 1, "entries" => entries))
      rescue StandardError
        nil # persisting is an optimization, never an error
      end
      private_class_method :persist_status_cache

      def status_uncached(path)
        read(path)
        :ready
      rescue IncompletePackageError
        :syncing
      rescue InvalidPackageError
        :invalid
      rescue StandardError
        :syncing
      end
      private_class_method :status_uncached

      # Cheap checks before touching the ZIP machinery (brief: ends with
      # .scanpkg, size > 0).
      def pre_flight(path)
        raise IncompletePackageError, "#{SYNCING_MESSAGE} (no existe: #{path})" unless File.file?(path)

        unless File.extname(path).casecmp(".scanpkg").zero?
          raise InvalidPackageError, "el archivo no termina en .scanpkg: #{path}"
        end

        raise IncompletePackageError, "#{SYNCING_MESSAGE} (tamaño 0)" if File.size(path).zero?
      end
      private_class_method :pre_flight

      # Verifies the optional sidecar hash. Missing sidecar → proceed (advisory).
      # Present but mismatched → treat as still-syncing and let the user retry.
      def verify_sidecar(path)
        sidecar = "#{path}.sha256"
        return unless File.file?(sidecar)

        expected = File.read(sidecar).strip.split(/\s+/).first
        return if expected.nil? || expected.empty?

        actual = Digest::SHA256.file(path).hexdigest
        return if actual.casecmp(expected).zero?

        raise IncompletePackageError,
              "#{SYNCING_MESSAGE} (SHA-256 no coincide con el sidecar)"
      end
      private_class_method :verify_sidecar

      def require_members(reader)
        missing = REQUIRED_MEMBERS.reject { |m| reader.include?(m) }
        return if missing.empty?

        raise IncompletePackageError,
              "#{SYNCING_MESSAGE} (faltan miembros: #{missing.join(', ')})"
      end
      private_class_method :require_members

      def read_json(reader, member)
        JSON.parse(reader.read(member))
      rescue JSON::ParserError => e
        raise IncompletePackageError, "#{SYNCING_MESSAGE} (#{member} no es JSON válido: #{e.message})"
      rescue ZipReader::Error => e
        raise IncompletePackageError, "#{SYNCING_MESSAGE} (#{e.message})"
      end
      private_class_method :read_json
    end
  end
end
