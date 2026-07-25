# frozen_string_literal: true

require "fileutils"
require "digest"
require_relative "cache_manager"

module ScanToSketchUp
  module ScanPkg
    # Downloads a cloud scan into the local cache, mirroring CacheManager so the
    # rest of the pipeline is unchanged. Cache files are named by scanId
    # (<scanId>.scanpkg) so a re-open reuses the same entry and can be looked up
    # deterministically (the browser's display name comes from projectName via
    # CloudScanner, not this filename).
    #
    # PERSISTENCE: if the package is already cached and its SHA-256 matches the
    # expected hash from the scan metadata, the download is SKIPPED (no network) —
    # so opening the dialog / previewing repeatedly does not re-download.
    module CloudCacheManager
      Error = Class.new(StandardError)

      module_function

      # Local cache path for a scanId (may not exist yet).
      def cache_path_for(scan_id, cache_dir = CacheManager.default_cache_dir)
        File.join(cache_dir, "#{scan_id}.scanpkg")
      end

      # True when the scan is already cached with the expected SHA-256 (if known).
      def cached?(meta, cache_dir = CacheManager.default_cache_dir)
        scan_id = meta["id"] || meta[:id]
        return false if scan_id.to_s.empty?

        dest = cache_path_for(scan_id, cache_dir)
        return false unless File.file?(dest)

        expected = normalize_hex(meta["sha256"] || meta[:sha256])
        return true if expected.nil? # cached, no hash to check against

        Digest::SHA256.file(dest).hexdigest == expected
      end

      # Downloads (or reuses) the scan into +cache_dir+. Returns the local path.
      def download_to_cache(meta, client, cache_dir = CacheManager.default_cache_dir)
        scan_id = meta["id"] || meta[:id]
        raise Error, "metadata sin id de escaneo" if scan_id.to_s.empty?

        FileUtils.mkdir_p(cache_dir)
        dest = cache_path_for(scan_id, cache_dir)
        expected_meta = normalize_hex(meta["sha256"] || meta[:sha256])

        # Reuse: cached file whose hash matches the metadata → skip the network.
        if File.file?(dest) && expected_meta && Digest::SHA256.file(dest).hexdigest == expected_meta
          write_sidecar(dest, expected_meta) unless File.file?("#{dest}.sha256")
          return dest
        end

        tmp = "#{dest}.part"
        declared = client.download_scan(scan_id, tmp)
        expected = normalize_hex(declared) || expected_meta
        actual = Digest::SHA256.file(tmp).hexdigest
        if expected && expected != actual
          raise Error, "SHA-256 del paquete descargado no coincide (esperado #{expected}, obtenido #{actual})"
        end

        FileUtils.mv(tmp, dest)
        write_sidecar(dest, expected || actual)
        dest
      ensure
        FileUtils.rm_f(tmp) if tmp && File.exist?(tmp) && !File.exist?(dest)
      end

      # Removes any locally cached copy of a cloud scan (the .scanpkg + its
      # sidecar), e.g. after the scan was deleted from the cloud. No-op when
      # nothing is cached.
      def forget(scan_id, cache_dir = CacheManager.default_cache_dir)
        dest = cache_path_for(scan_id, cache_dir)
        FileUtils.rm_f(dest)
        FileUtils.rm_f("#{dest}.sha256")
      end

      def write_sidecar(pkg_path, hex)
        File.write("#{pkg_path}.sha256", "#{hex}  #{File.basename(pkg_path)}\n")
      end

      def normalize_hex(value)
        s = value.to_s.strip.downcase
        s =~ /\A[0-9a-f]{64}\z/ ? s : nil
      end
    end
  end
end
