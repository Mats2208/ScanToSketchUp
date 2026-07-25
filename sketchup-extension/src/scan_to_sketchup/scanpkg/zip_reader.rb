# frozen_string_literal: true

require "zlib"

module ScanToSketchUp
  module ScanPkg
    # A minimal, dependency-free ZIP reader for .scanpkg packages.
    #
    # Why hand-rolled: SketchUp's embedded Ruby ships +zlib+ but not the
    # +rubyzip+ gem, and we don't want to vendor a third-party dependency into
    # the .rbz. This reads the ZIP central directory and inflates each member
    # with Zlib, which is all a .scanpkg needs (the Python producer writes
    # ZIP_DEFLATED / STORED members only). It is pure Ruby with no SketchUp
    # dependency, so it is unit-testable against the real fixture ZIP.
    #
    # Supported: STORED (method 0) and DEFLATE (method 8). Anything else raises.
    # Encryption, ZIP64, and multi-disk archives are intentionally unsupported;
    # a .scanpkg is a small, single-disk, unencrypted archive.
    class ZipReader
      # Raised for anything that is not a well-formed, supported ZIP.
      class Error < StandardError; end

      EOCD_SIGNATURE = 0x06054b50
      CENTRAL_DIR_SIGNATURE = 0x02014b50
      LOCAL_HEADER_SIGNATURE = 0x04034b50

      METHOD_STORED = 0
      METHOD_DEFLATE = 8

      # An entry parsed from the central directory.
      Entry = Struct.new(
        :name, :compression_method, :compressed_size,
        :uncompressed_size, :local_header_offset, :crc32,
        keyword_init: true
      )

      # Opens +path+, reads the whole file into memory (packages are small), and
      # yields the reader. Returns the block's value. Without a block, returns the
      # reader (the data is already buffered, so there is nothing to close).
      def self.open(path)
        data = File.binread(path)
        reader = new(data)
        block_given? ? yield(reader) : reader
      end

      # +data+ is the raw binary content of the .scanpkg file.
      def initialize(data)
        @data = data.b
        @entries_by_name = parse_central_directory
      end

      # Array of entry names present in the archive, e.g. "manifest.json".
      def names
        @entries_by_name.keys
      end

      # The parsed Entry structs.
      def entries
        @entries_by_name.values
      end

      def include?(name)
        @entries_by_name.key?(name)
      end

      # Returns the decompressed bytes of +name+ (binary String). Raises
      # ZipReader::Error if the member is missing or uses an unsupported method.
      def read(name)
        entry = @entries_by_name[name]
        raise Error, "member not found in package: #{name}" unless entry

        inflate(entry)
      end

      private

      def parse_central_directory
        eocd_offset = find_eocd_offset
        # EOCD layout: sig(4) disk(2) cd_disk(2) disk_entries(2) total_entries(2)
        # cd_size(4) cd_offset(4) comment_len(2)
        total_entries = read_u16(eocd_offset + 10)
        cd_offset = read_u32(eocd_offset + 16)

        entries = {}
        offset = cd_offset
        total_entries.times do
          signature = read_u32(offset)
          unless signature == CENTRAL_DIR_SIGNATURE
            raise Error, "bad central directory signature at offset #{offset}"
          end

          method = read_u16(offset + 10)
          crc32 = read_u32(offset + 16)
          compressed_size = read_u32(offset + 20)
          uncompressed_size = read_u32(offset + 24)
          name_len = read_u16(offset + 28)
          extra_len = read_u16(offset + 30)
          comment_len = read_u16(offset + 32)
          local_offset = read_u32(offset + 42)
          name = @data[offset + 46, name_len].force_encoding(Encoding::UTF_8)

          entries[name] = Entry.new(
            name: name,
            compression_method: method,
            compressed_size: compressed_size,
            uncompressed_size: uncompressed_size,
            local_header_offset: local_offset,
            crc32: crc32
          )

          offset += 46 + name_len + extra_len + comment_len
        end
        entries
      end

      # Scans backward for the End Of Central Directory record. The ZIP comment is
      # empty for .scanpkg, so this is effectively an exact offset, but we scan to
      # stay correct if a comment is ever added.
      def find_eocd_offset
        min_len = 22
        raise Error, "file too small to be a ZIP" if @data.bytesize < min_len

        max_back = [@data.bytesize, min_len + 0xFFFF].min
        start = @data.bytesize - min_len
        stop = @data.bytesize - max_back
        pos = start
        while pos >= stop
          return pos if read_u32(pos) == EOCD_SIGNATURE

          pos -= 1
        end
        raise Error, "not a ZIP archive (no EOCD found)"
      end

      def inflate(entry)
        # Local header: sig(4) version(2) flags(2) method(2) time(2) date(2)
        # crc(4) csize(4) usize(4) name_len(2) extra_len(2). The name/extra
        # lengths in the local header may differ from the central directory, so
        # read them here to locate the data.
        base = entry.local_header_offset
        unless read_u32(base) == LOCAL_HEADER_SIGNATURE
          raise Error, "bad local header for #{entry.name}"
        end

        name_len = read_u16(base + 26)
        extra_len = read_u16(base + 28)
        data_start = base + 30 + name_len + extra_len
        compressed = @data[data_start, entry.compressed_size]

        raw =
          case entry.compression_method
          when METHOD_STORED
            compressed
          when METHOD_DEFLATE
            # Raw DEFLATE stream (no zlib header) -> negative window bits.
            inflate_raw(compressed)
          else
            raise Error, "unsupported compression method #{entry.compression_method} for #{entry.name}"
          end

        verify_crc(entry, raw)
        raw
      end

      def inflate_raw(compressed)
        zstream = Zlib::Inflate.new(-Zlib::MAX_WBITS)
        out = zstream.inflate(compressed)
        out << zstream.finish
        zstream.close
        out
      rescue Zlib::Error => e
        raise Error, "failed to inflate member: #{e.message}"
      end

      def verify_crc(entry, raw)
        return if entry.crc32.zero? && raw.empty?

        actual = Zlib.crc32(raw)
        return if actual == entry.crc32

        raise Error, "CRC mismatch for #{entry.name} (corrupt or still syncing)"
      end

      def read_u16(offset)
        @data[offset, 2].unpack1("v")
      end

      def read_u32(offset)
        @data[offset, 4].unpack1("V")
      end
    end
  end
end
