# frozen_string_literal: true

require "base64"
require_relative "zip_reader"

module ScanToSketchUp
  module ScanPkg
    # Reads the optional preview.png out of a .scanpkg and returns it as a data-URI
    # (for a thumbnail in the browser), or nil when the package has no preview /
    # is unreadable. Pure file I/O + the existing ZipReader; safe to call on any
    # local or cached .scanpkg.
    module PreviewExtractor
      module_function

      # Memoized per (path, mtime, size): listing scans used to unzip every
      # package on every refresh, freezing the UI with many local .scanpkg.
      CACHE_MAX = 500

      def data_uri(scanpkg_path)
        return nil unless scanpkg_path && File.file?(scanpkg_path)

        stat = File.stat(scanpkg_path)
        key = [stat.mtime, stat.size]
        @cache ||= {}
        cached = @cache[scanpkg_path]
        return cached[1] if cached && cached[0] == key

        png = ZipReader.open(scanpkg_path) { |z| z.include?("preview.png") ? z.read("preview.png") : nil }
        uri = (png.nil? || png.empty?) ? nil : "data:image/png;base64,#{Base64.strict_encode64(png)}"
        @cache.clear if @cache.size >= CACHE_MAX
        @cache[scanpkg_path] = [key, uri]
        uri
      rescue StandardError
        nil
      end

      def clear_cache!
        @cache = {}
      end
    end
  end
end
