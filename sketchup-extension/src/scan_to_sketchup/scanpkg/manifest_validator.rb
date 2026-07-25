# frozen_string_literal: true

require_relative "../version"

module ScanToSketchUp
  module ScanPkg
    # Validates a parsed manifest.json Hash against the frozen 0.1.0 contract
    # (shared/docs/SCANPKG_SPEC.md 3, shared/schemas/manifest.schema.json).
    #
    # Pure Ruby, no SketchUp. Instead of raising for *expected* states (an
    # incompatible version, a package still being written) it returns a
    # structured Result so the UI/importer can present a clear message and offer
    # a retry. Genuinely malformed input (nil, not a Hash) raises.
    module ManifestValidator
      REQUIRED_FIELDS = %w[
        format formatVersion scanId projectName createdAt
        units status sceneFile meshFile measurementsFile generator
      ].freeze

      # Outcome of validation. +ok+ is true only when there are no errors.
      # +warnings+ never block import (e.g. status "draft").
      Result = Struct.new(:ok, :errors, :warnings, keyword_init: true) do
        def ok?
          ok
        end
      end

      module_function

      def validate(manifest)
        raise ArgumentError, "manifest must be a Hash" unless manifest.is_a?(Hash)

        errors = []
        warnings = []

        missing = REQUIRED_FIELDS.reject { |f| manifest.key?(f) }
        errors << "missing required field(s): #{missing.join(', ')}" unless missing.empty?

        check_const(manifest, "format", "scanpkg", errors)
        check_const(manifest, "units", "meters", errors)
        check_const(manifest, "sceneFile", "scene.json", errors)
        check_const(manifest, "meshFile", "reference_mesh.ply", errors)
        check_const(manifest, "measurementsFile", "measurements.json", errors)

        validate_format_version(manifest["formatVersion"], errors)
        validate_status(manifest["status"], errors, warnings)

        Result.new(ok: errors.empty?, errors: errors, warnings: warnings)
      end

      # Parses a "MAJOR.MINOR.PATCH" string into [major, minor, patch] integers,
      # or nil if it does not match the contract pattern.
      def parse_version(version)
        return nil unless version.is_a?(String)
        return nil unless version =~ /\A(\d+)\.(\d+)\.(\d+)\z/

        [Regexp.last_match(1).to_i, Regexp.last_match(2).to_i, Regexp.last_match(3).to_i]
      end

      def check_const(manifest, key, expected, errors)
        return unless manifest.key?(key)

        actual = manifest[key]
        return if actual == expected

        errors << "#{key} must be #{expected.inspect}, got #{actual.inspect}"
      end
      private_class_method :check_const

      def validate_format_version(version, errors)
        parsed = parse_version(version)
        if parsed.nil?
          errors << "formatVersion #{version.inspect} is not a valid MAJOR.MINOR.PATCH version"
          return
        end

        major = parsed[0]
        return if major == ScanToSketchUp::SUPPORTED_FORMAT_MAJOR

        errors << "unsupported formatVersion #{version} " \
                  "(this build understands major #{ScanToSketchUp::SUPPORTED_FORMAT_MAJOR})"
      end
      private_class_method :validate_format_version

      def validate_status(status, errors, warnings)
        case status
        when "complete"
          # ready to import
        when "draft"
          warnings << "package status is \"draft\" — it may still be syncing or incomplete"
        when nil
          # already reported by the missing-fields check
        else
          errors << "status must be \"complete\" or \"draft\", got #{status.inspect}"
        end
      end
      private_class_method :validate_status
    end
  end
end
