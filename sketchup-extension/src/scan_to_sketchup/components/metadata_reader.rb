# frozen_string_literal: true

module ScanToSketchUp
  module Components
    # Parses and validates a single component metadata Hash (one entry of
    # components/index.json) into a typed ComponentDef. Pure Ruby, no SketchUp,
    # so it is unit-testable.
    module MetadataReader
      class ParseError < StandardError; end

      REQUIRED = %w[componentId name category mountType widthM depthM heightM].freeze
      MOUNT_TYPES = %w[floor wall ceiling free].freeze

      # A component definition. +file+ is a relative .skp path (may be absent);
      # +primitive+ is the fallback shape used when the .skp is missing (hybrid
      # library). +dims_m+ is [widthM, depthM, heightM]. +kind+ is "component"
      # or "assembly" (a container .skp wrapping several components).
      ComponentDef = Struct.new(
        :component_id, :name, :category, :file, :mount_type,
        :width_m, :depth_m, :height_m, :origin_convention,
        :primitive, :clearance, :connections, :thumb, :kind,
        keyword_init: true
      ) do
        def dims_m
          [width_m, depth_m, height_m]
        end
      end

      module_function

      def parse(entry)
        raise ParseError, "component must be a Hash" unless entry.is_a?(Hash)

        missing = REQUIRED.reject { |k| entry.key?(k) }
        raise ParseError, "component missing field(s): #{missing.join(', ')}" unless missing.empty?

        mount = entry["mountType"]
        raise ParseError, "mountType inválido: #{mount.inspect}" unless MOUNT_TYPES.include?(mount)

        unless entry["file"] || entry["primitive"]
          raise ParseError, "componente #{entry['componentId']} necesita 'file' o 'primitive'"
        end

        ComponentDef.new(
          component_id: entry["componentId"],
          name: entry["name"],
          category: entry["category"],
          file: entry["file"],
          mount_type: mount,
          width_m: num(entry, "widthM"),
          depth_m: num(entry, "depthM"),
          height_m: num(entry, "heightM"),
          origin_convention: entry["originConvention"] || "center",
          primitive: entry["primitive"],
          clearance: entry["clearance"] || {},
          connections: entry["connections"] || [],
          thumb: entry["thumb"],
          kind: (entry["kind"] == "assembly" ? "assembly" : "component")
        )
      end

      def num(entry, key)
        v = entry[key]
        raise ParseError, "#{key} debe ser un número > 0, es #{v.inspect}" unless v.is_a?(Numeric) && v > 0

        v.to_f
      end
      private_class_method :num
    end
  end
end
