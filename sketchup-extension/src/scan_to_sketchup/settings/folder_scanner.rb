# frozen_string_literal: true

require "fileutils"
require_relative "settings"
require_relative "../scanpkg/package_reader"

module ScanToSketchUp
  module Settings
    # Scans a local folder for .scanpkg packages and reports each one's status
    # for the project browser. Pure Ruby (filesystem + PackageReader, no
    # SketchUp), so it is testable against ../shared/examples.
    #
    # This never imports or mutates anything — it only lists and badges. The
    # actual import always goes through the cache (CacheManager) on the file the
    # user explicitly selects.
    module FolderScanner
      # One row in the Projects list.
      ProjectEntry = Struct.new(
        :name, :path, :size_bytes, :mtime, :status, :imported, :folder_id,
        keyword_init: true
      )

      module_function

      # Returns an Array<ProjectEntry> for every *.scanpkg directly in +folder+,
      # sorted by most-recently-modified first. Returns [] when the folder is
      # nil / missing (the browser shows an empty list, not an error).
      #
      # +compute_status+ can be set false to skip the (relatively costly) ZIP
      # peek — useful for a fast first paint before badges are filled in.
      def scan(folder, compute_status: true)
        return [] if folder.nil? || folder.to_s.empty?
        return [] unless File.directory?(folder)

        paths = Dir.glob(File.join(folder, "*.scanpkg")).select { |p| File.file?(p) }
        entries = paths.map { |path| entry_for(path, compute_status) }
        entries.sort_by { |e| -e.mtime.to_f }
      end

      # Deletes a local .scanpkg (and its sidecar, if any) and forgets its
      # import record. Idempotent: a missing file is not an error. Returns true.
      def delete(path)
        FileUtils.rm_f(path)
        FileUtils.rm_f("#{path}.sha256")
        Settings.forget_import(path)
        true
      end

      def entry_for(path, compute_status)
        ProjectEntry.new(
          name: File.basename(path),
          path: path,
          size_bytes: File.size(path),
          mtime: File.mtime(path),
          status: compute_status ? ScanPkg::PackageReader.status(path) : :unknown,
          imported: Settings.imported?(path)
        )
      end
      private_class_method :entry_for
    end
  end
end
