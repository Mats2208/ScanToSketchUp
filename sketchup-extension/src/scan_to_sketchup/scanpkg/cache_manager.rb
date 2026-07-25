# frozen_string_literal: true

require "fileutils"
require "digest"
require "tmpdir"

module ScanToSketchUp
  module ScanPkg
    # Owns the local cache. The golden rule (SCANPKG_SPEC / brief): never open,
    # validate or unzip the file that lives in the Google Drive folder — it may
    # still be syncing. Always copy it to a local cache first and work on the
    # copy. This module does only that file I/O; it is pure Ruby (no SketchUp)
    # so the copy logic is testable with a temp directory.
    module CacheManager
      module_function

      # Copies +source_path+ into +cache_dir+ (created if needed) and returns the
      # destination path. Any accompanying "<name>.scanpkg.sha256" sidecar is
      # copied too so the integrity check can run against the cached copy.
      #
      # The copy is atomic-ish: it writes to a ".part" temp name and renames on
      # success, so a reader never sees a half-copied package in the cache.
      def copy_to_cache(source_path, cache_dir)
        FileUtils.mkdir_p(cache_dir)
        dest = File.join(cache_dir, File.basename(source_path))

        # When the source is ALREADY the cached file (e.g. a cloud download that
        # landed in the cache), there is nothing to copy — copying a file onto
        # itself raises "same file". Just use it in place.
        if File.expand_path(source_path) != File.expand_path(dest)
          tmp = "#{dest}.part"
          FileUtils.cp(source_path, tmp)
          FileUtils.mv(tmp, dest)
        end

        sidecar = "#{source_path}.sha256"
        dest_sidecar = "#{dest}.sha256"
        if File.file?(sidecar) && File.expand_path(sidecar) != File.expand_path(dest_sidecar)
          FileUtils.cp(sidecar, dest_sidecar)
        end

        dest
      ensure
        FileUtils.rm_f(tmp) if tmp && File.exist?(tmp) && !File.exist?(dest)
      end

      # Default per-user cache directory. Windows: %LOCALAPPDATA%\ScanToSketchUp\cache.
      # Falls back to a temp-based path when the env var is absent (e.g. tests on
      # another platform).
      def default_cache_dir
        base = ENV["LOCALAPPDATA"] || ENV["TMPDIR"] || Dir.tmpdir
        File.join(base, "ScanToSketchUp", "cache")
      end
    end
  end
end
