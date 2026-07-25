# frozen_string_literal: true

module ScanToSketchUp
  module ScanPkg
    # Minimal ASCII PLY parser for reference_mesh.ply (see SCANPKG_SPEC.md 6).
    # Pure Ruby, no SketchUp, no external gem — the reference mesh is a small
    # coarse canvas, not a photorealistic reconstruction, so a tiny parser is all
    # we need and there is no reason to pull in a heavy PLY dependency.
    #
    # Supports: `format ascii 1.0`, an `element vertex N` block with float x/y/z
    # (extra vertex properties are read and ignored), and an `element face M`
    # block with `property list <count-type> <index-type> vertex_indices`.
    module PlyParser
      class ParseError < StandardError; end

      Mesh = Struct.new(:vertices, :faces, keyword_init: true) do
        def vertex_count
          vertices.length
        end

        def face_count
          faces.length
        end
      end

      module_function

      def parse(text)
        lines = text.to_s.split(/\r?\n/)
        raise ParseError, "no es un PLY" unless lines.first&.strip == "ply"

        header, body_start = parse_header(lines)
        vertices = read_vertices(lines, body_start, header)
        faces = read_faces(lines, body_start + header[:vertex_count], header)
        Mesh.new(vertices: vertices, faces: faces)
      end

      def parse_header(lines)
        header = { vertex_count: 0, face_count: 0, vertex_props: 0 }
        current = nil
        idx = 0
        lines.each_with_index do |raw, i|
          line = raw.strip
          case line
          when "ply", "" then next
          when /\Aformat\s+ascii/ then next
          when /\Acomment/ then next
          when /\Aelement\s+vertex\s+(\d+)/
            current = :vertex
            header[:vertex_count] = Regexp.last_match(1).to_i
          when /\Aelement\s+face\s+(\d+)/
            current = :face
            header[:face_count] = Regexp.last_match(1).to_i
          when /\Aproperty/
            header[:vertex_props] += 1 if current == :vertex
          when "end_header"
            idx = i + 1
            break
          else
            next if line.start_with?("format")

            raise ParseError, "línea de header no reconocida: #{line.inspect}"
          end
        end
        raise ParseError, "falta end_header" if idx.zero?

        [header, idx]
      end
      private_class_method :parse_header

      def read_vertices(lines, start, header)
        Array.new(header[:vertex_count]) do |i|
          parts = lines[start + i].to_s.split(/\s+/).reject(&:empty?)
          raise ParseError, "vértice #{i} incompleto" if parts.length < 3

          [parts[0].to_f, parts[1].to_f, parts[2].to_f]
        end
      end
      private_class_method :read_vertices

      def read_faces(lines, start, header)
        Array.new(header[:face_count]) do |i|
          parts = lines[start + i].to_s.split(/\s+/).reject(&:empty?).map(&:to_i)
          raise ParseError, "cara #{i} vacía" if parts.empty?

          count = parts[0]
          indices = parts[1, count]
          raise ParseError, "cara #{i} declara #{count} índices pero tiene #{indices&.length}" \
            unless indices && indices.length == count

          indices
        end
      end
      private_class_method :read_faces
    end
  end
end
