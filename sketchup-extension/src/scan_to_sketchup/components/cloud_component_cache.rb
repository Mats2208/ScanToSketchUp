# frozen_string_literal: true

require "fileutils"
require "digest"
require "base64"
require "json"
require "tmpdir"

module ScanToSketchUp
  module Components
    # Materializes the user's CLOUD component library into the exact on-disk
    # layout that Components::Library already understands:
    #
    #   <cache>/index.json
    #   <cache>/<category>/<id>.skp     (only for components that have a .skp)
    #   <cache>/thumbs/<id>.png         (decoded from the inline base64 thumb)
    #
    # So once synced, the existing Library.load / PlacementEngine / Components UI
    # work UNCHANGED against <cache> — this is the component analogue of
    # ScanPkg::CloudCacheManager. Pure file I/O + a Cloud::Client (injected), no
    # SketchUp API, so it is unit-testable.
    module CloudComponentCache
      Error = Class.new(StandardError)

      module_function

      # Per-user cache dir. Windows: %LOCALAPPDATA%\ScanToSketchUp\cloud-components\<userId>.
      def default_cache_dir(user_id)
        base = ENV["LOCALAPPDATA"] || ENV["TMPDIR"] || Dir.tmpdir
        File.join(base, "ScanToSketchUp", "cloud-components", user_id.to_s)
      end

      def index_path(cache_dir)
        File.join(cache_dir, "index.json")
      end

      # Pulls the remote list and writes the local library (index + thumbs).
      # Returns +cache_dir+. Metadata-only: .skp files are NOT downloaded here —
      # they are fetched lazily via ensure_skp when a component is placed. This
      # keeps sync to one GET + small writes instead of freezing SketchUp while
      # every .skp in the library downloads serially.
      def sync(client, cache_dir)
        FileUtils.mkdir_p(cache_dir)
        entries = client.list_components.map { |c| materialize(c, cache_dir) }
        write_index(cache_dir, entries)
        cache_dir
      end

      # Converts one cloud component (API camelCase) into a local index.json entry,
      # writing its thumb into the cache layout. The .skp entry keeps the expected
      # path + SHA so ensure_skp can materialize it on demand.
      def materialize(component, cache_dir)
        id = component["id"]
        category = component["category"] || "equipos"
        entry = {
          "componentId" => id,
          "name" => component["name"] || id,
          "category" => category,
          "mountType" => component["mountType"] || "free",
          "widthM" => component["widthM"],
          "depthM" => component["depthM"],
          "heightM" => component["heightM"],
          "originConvention" => component["originConvention"] || "center",
          "primitive" => component["primitive"],
          "clearance" => component["clearance"] || {},
          "connections" => component["connections"] || [],
          "kind" => component["kind"]
        }.compact

        if (thumb = component["thumb"]).to_s.start_with?("data:image")
          rel = File.join("thumbs", "#{id}.png")
          write_data_uri(File.join(cache_dir, rel), thumb)
          entry["thumb"] = rel.tr("\\", "/")
        end

        if component["hasSkp"]
          entry["file"] = File.join(category, "#{id}.skp").tr("\\", "/")
          entry["skpSha256"] = normalize_hex(component["sha256"])
        end

        entry.compact
      end

      # Guarantees the .skp for +component_id+ exists in the cache, downloading
      # it (SHA-verified) only when missing or stale vs the index's skpSha256.
      # Returns the absolute path, or nil when the component declares no file.
      # Raises Error on network/checksum failure.
      def ensure_skp(client, cache_dir, component_id)
        entry = index_entry(cache_dir, component_id)
        raise Error, "componente no está en el índice del caché: #{component_id}" unless entry

        rel = entry["file"]
        return nil if rel.to_s.empty?

        dest = File.join(cache_dir, rel)
        expected = normalize_hex(entry["skpSha256"])
        if File.file?(dest)
          return dest if expected.nil? || sidecar_sha(dest) == expected

          # No/stale sidecar but the file is here (e.g. cached by the old eager
          # sync): hash it once instead of re-downloading — this also keeps
          # already-downloaded components placeable offline.
          actual = Digest::SHA256.file(dest).hexdigest
          if actual == expected
            write_sidecar(dest, actual)
            return dest
          end
        end

        download_skp(client, component_id, dest, expected)
        write_sidecar(dest, expected || Digest::SHA256.file(dest).hexdigest)
        dest
      end

      # Removes one component from the cached library: index entry + .skp,
      # sidecar and thumb. Pure local file I/O — no network, no full re-sync.
      def remove_entry(cache_dir, component_id)
        entries = index_entries(cache_dir)
        entry = entries.find { |e| e["componentId"] == component_id }
        write_index(cache_dir, entries.reject { |e| e["componentId"] == component_id })
        return unless entry

        %w[file thumb].each do |key|
          rel = entry[key]
          next if rel.to_s.empty?

          abs = File.join(cache_dir, rel)
          FileUtils.rm_f(abs)
          FileUtils.rm_f("#{abs}.sha256")
        end
      end

      # The signed-in user's cache dir derived from the persisted session, or nil.
      # Single source for a derivation that used to live in callbacks and the
      # library builder.
      def current_cache_dir(settings = ScanToSketchUp::Settings)
        session = settings.cloud_session
        uid = session && (session["user_id"] || session[:user_id])
        uid && default_cache_dir(uid)
      end

      def download_skp(client, id, dest, expected_sha)
        FileUtils.mkdir_p(File.dirname(dest))
        tmp = "#{dest}.part"
        declared = client.download_component_skp(id, tmp)
        expected = normalize_hex(declared) || normalize_hex(expected_sha)
        actual = Digest::SHA256.file(tmp).hexdigest
        if expected && expected != actual
          FileUtils.rm_f(tmp)
          raise Error, "SHA-256 del .skp descargado no coincide (#{id})"
        end
        FileUtils.mv(tmp, dest)
      ensure
        FileUtils.rm_f(tmp) if tmp && File.exist?(tmp) && !File.exist?(dest)
      end

      def write_data_uri(path, data_uri)
        FileUtils.mkdir_p(File.dirname(path))
        base64 = data_uri.sub(/\Adata:[^,]*,/, "")
        File.binwrite(path, Base64.decode64(base64))
      end

      def write_index(cache_dir, entries)
        File.write(index_path(cache_dir),
                   JSON.pretty_generate("formatVersion" => "1.0.0", "components" => entries))
      end

      # Raw index entries (hashes) from the cached index.json; [] when absent.
      def index_entries(cache_dir)
        index = index_path(cache_dir)
        return [] unless File.file?(index)

        data = JSON.parse(File.read(index))
        entries = data.is_a?(Hash) ? data["components"] : data
        entries.is_a?(Array) ? entries : []
      rescue JSON::ParserError
        []
      end

      def index_entry(cache_dir, component_id)
        index_entries(cache_dir).find { |e| e["componentId"] == component_id }
      end

      def write_sidecar(dest, sha)
        File.write("#{dest}.sha256", "#{sha}\n")
      end

      def sidecar_sha(dest)
        path = "#{dest}.sha256"
        File.file?(path) ? normalize_hex(File.read(path)) : nil
      end

      def normalize_hex(value)
        s = value.to_s.strip.downcase
        s =~ /\A[0-9a-f]{64}\z/ ? s : nil
      end
    end
  end
end
