# frozen_string_literal: true

require "time"
require_relative "../settings/folder_scanner"
require_relative "../settings/settings"

module ScanToSketchUp
  module Cloud
    # Lists remote scans as the SAME ProjectEntry rows the local FolderScanner
    # produces, so the existing project serialization (Callbacks#project_hash)
    # and the browser UI are reused unchanged. Pure mapping over a Client's
    # metadata; no download happens here (that is deferred to import).
    #
    # Cloud entries have no local path until downloaded, so:
    #   - path is a "cloud:<scanId>" pseudo-path (the scanId round-trips out).
    #   - status maps complete -> :ready, else :syncing (mirrors PackageReader).
    #   - imported is keyed by scanId via Settings.imported_scan?.
    module CloudScanner
      CLOUD_PREFIX = "cloud:"

      module_function

      def scan(client)
        client.list_scans.map { |meta| entry_for(meta) }
      end

      def entry_for(meta)
        Settings::FolderScanner::ProjectEntry.new(
          name: meta["projectName"] || meta["id"],
          path: "#{CLOUD_PREFIX}#{meta['id']}",
          size_bytes: meta["sizeBytes"],
          mtime: parse_time(meta["updatedAt"] || meta["createdAt"]),
          status: meta["status"] == "complete" ? :ready : :syncing,
          imported: Settings.imported_scan?(meta["id"]),
          folder_id: meta["folderId"]
        )
      end

      # Extracts the scanId from a "cloud:<scanId>" path (nil if not a cloud path).
      def scan_id_from_path(path)
        return nil unless path.to_s.start_with?(CLOUD_PREFIX)

        path.to_s.sub(CLOUD_PREFIX, "")
      end

      def parse_time(value)
        return value if value.is_a?(Time)
        return Time.at(0) if value.nil? || value.to_s.empty?

        Time.parse(value.to_s)
      rescue ArgumentError
        Time.at(0)
      end
    end
  end
end
