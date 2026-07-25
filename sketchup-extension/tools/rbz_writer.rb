# frozen_string_literal: true

require "zlib"

module ScanToSketchUp
  module Tools
    # Writes a STORED (uncompressed) ZIP — sufficient for a .rbz, which SketchUp
    # installs like any ZIP. STORED means no external compression dependency and
    # the file round-trips through our own ScanPkg::ZipReader. Pure Ruby, so the
    # build step needs nothing but a Ruby interpreter.
    module RbzWriter
      LOCAL_SIG = 0x04034b50
      CENTRAL_SIG = 0x02014b50
      EOCD_SIG = 0x06054b50
      # DOS timestamp 1980-01-01 00:00 (deterministic builds, no Date.now).
      DOS_TIME = 0
      DOS_DATE = 0x0021

      module_function

      # +entries+: Array of [arcname(String), bytes(String)]. Writes the ZIP to
      # +output_path+ and returns the number of entries.
      def write(output_path, entries)
        buffer = +""
        buffer.force_encoding(Encoding::BINARY)
        central = +""
        central.force_encoding(Encoding::BINARY)

        entries.each do |arcname, bytes|
          data = bytes.b
          name = arcname.b
          crc = Zlib.crc32(data)
          offset = buffer.bytesize

          buffer << local_header(name, crc, data.bytesize)
          buffer << data
          central << central_header(name, crc, data.bytesize, offset)
        end

        cd_offset = buffer.bytesize
        buffer << central
        buffer << eocd(entries.length, central.bytesize, cd_offset)

        File.binwrite(output_path, buffer)
        entries.length
      end

      # Collects [arcname, bytes] for every file under +base_dir+/+subdir+,
      # arcnames prefixed with +prefix+ and using forward slashes.
      def collect(base_dir, subdir, prefix)
        root = File.join(base_dir, subdir)
        Dir.glob(File.join(root, "**", "*")).select { |p| File.file?(p) }.map do |path|
          rel = path[(base_dir.length + 1)..].tr("\\", "/")
          arc = prefix.empty? ? rel : "#{prefix}/#{rel}"
          [arc, File.binread(path)]
        end
      end

      def local_header(name, crc, size)
        [
          LOCAL_SIG, 20, 0, 0, DOS_TIME, DOS_DATE,
          crc, size, size, name.bytesize, 0
        ].pack("VvvvvvVVVvv") + name
      end
      private_class_method :local_header

      def central_header(name, crc, size, offset)
        [
          CENTRAL_SIG, 20, 20, 0, 0, DOS_TIME, DOS_DATE,
          crc, size, size, name.bytesize, 0, 0, 0, 0, 0, offset
        ].pack("VvvvvvvVVVvvvvvVV") + name
      end
      private_class_method :central_header

      def eocd(count, cd_size, cd_offset)
        [EOCD_SIG, 0, 0, count, count, cd_size, cd_offset, 0].pack("VvvvvVVv")
      end
      private_class_method :eocd
    end
  end
end
