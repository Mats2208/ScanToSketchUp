import Foundation

/// Minimal ZIP writer/reader using the STORE method (no compression) with a
/// hand-rolled CRC-32, so `.scanpkg` packaging needs zero third-party
/// dependencies and no unavailable Foundation ZIP API. Python's `zipfile` and
/// standard unzip tools read STORE entries transparently.
public enum SimpleZip {

    public struct Entry {
        public let name: String
        public let data: Data
        public init(name: String, data: Data) {
            self.name = name
            self.data = data
        }
    }

    // MARK: - CRC-32
    private static let crcTable: [UInt32] = {
        (0..<256).map { i -> UInt32 in
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
            }
            return c
        }
    }()

    public static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for byte in data {
            c = crcTable[Int((c ^ UInt32(byte)) & 0xFF)] ^ (c >> 8)
        }
        return c ^ 0xFFFFFFFF
    }

    // MARK: - Little-endian helpers
    private static func le16(_ v: UInt16, into d: inout Data) {
        d.append(UInt8(v & 0xFF)); d.append(UInt8((v >> 8) & 0xFF))
    }
    private static func le32(_ v: UInt32, into d: inout Data) {
        d.append(UInt8(v & 0xFF)); d.append(UInt8((v >> 8) & 0xFF))
        d.append(UInt8((v >> 16) & 0xFF)); d.append(UInt8((v >> 24) & 0xFF))
    }

    // Fixed MS-DOS date/time (2026-01-01 12:00:00) for reproducibility.
    private static let dosTime: UInt16 = (12 << 11) | (0 << 5) | 0
    private static let dosDate: UInt16 = (UInt16(2026 - 1980) << 9) | (1 << 5) | 1

    // MARK: - Write
    public static func archive(_ entries: [Entry]) -> Data {
        var out = Data()
        var central = Data()
        var offsets: [(Entry, UInt32, UInt32)] = []  // entry, crc, localOffset

        for entry in entries {
            let nameBytes = Array(entry.name.utf8)
            let crc = crc32(entry.data)
            let localOffset = UInt32(out.count)

            // Local file header
            le32(0x04034b50, into: &out)
            le16(20, into: &out)                       // version needed
            le16(0, into: &out)                        // flags
            le16(0, into: &out)                        // method: store
            le16(dosTime, into: &out)
            le16(dosDate, into: &out)
            le32(crc, into: &out)
            le32(UInt32(entry.data.count), into: &out) // compressed size
            le32(UInt32(entry.data.count), into: &out) // uncompressed size
            le16(UInt16(nameBytes.count), into: &out)
            le16(0, into: &out)                         // extra len
            out.append(contentsOf: nameBytes)
            out.append(entry.data)

            offsets.append((entry, crc, localOffset))
        }

        for (entry, crc, localOffset) in offsets {
            let nameBytes = Array(entry.name.utf8)
            le32(0x02014b50, into: &central)
            le16(20, into: &central)                   // version made by
            le16(20, into: &central)                   // version needed
            le16(0, into: &central)                    // flags
            le16(0, into: &central)                    // method
            le16(dosTime, into: &central)
            le16(dosDate, into: &central)
            le32(crc, into: &central)
            le32(UInt32(entry.data.count), into: &central)
            le32(UInt32(entry.data.count), into: &central)
            le16(UInt16(nameBytes.count), into: &central)
            le16(0, into: &central)                    // extra
            le16(0, into: &central)                    // comment
            le16(0, into: &central)                    // disk number
            le16(0, into: &central)                    // internal attrs
            le32(0o644 << 16, into: &central)          // external attrs
            le32(localOffset, into: &central)
            central.append(contentsOf: nameBytes)
        }

        let centralOffset = UInt32(out.count)
        let centralSize = UInt32(central.count)
        out.append(central)

        // End of central directory
        le32(0x06054b50, into: &out)
        le16(0, into: &out)
        le16(0, into: &out)
        le16(UInt16(entries.count), into: &out)
        le16(UInt16(entries.count), into: &out)
        le32(centralSize, into: &out)
        le32(centralOffset, into: &out)
        le16(0, into: &out)
        return out
    }

    // MARK: - Read (STORE only; sufficient for our own packages)
    public enum ReadError: Error { case truncated, badSignature, unsupportedMethod }

    public static func entries(from data: Data) throws -> [String: Data] {
        var result: [String: Data] = [:]
        var i = data.startIndex

        func u16(_ off: Int) -> UInt16 {
            UInt16(data[data.startIndex + off]) | (UInt16(data[data.startIndex + off + 1]) << 8)
        }

        while i + 4 <= data.endIndex {
            let sig = UInt32(data[i]) | (UInt32(data[i + 1]) << 8)
                | (UInt32(data[i + 2]) << 16) | (UInt32(data[i + 3]) << 24)
            if sig != 0x04034b50 { break } // reached central directory
            guard i + 30 <= data.endIndex else { throw ReadError.truncated }

            func read16(_ o: Int) -> Int { Int(data[i + o]) | (Int(data[i + o + 1]) << 8) }
            func read32(_ o: Int) -> Int {
                Int(data[i + o]) | (Int(data[i + o + 1]) << 8)
                    | (Int(data[i + o + 2]) << 16) | (Int(data[i + o + 3]) << 24)
            }

            let method = read16(8)
            let compSize = read32(18)
            let nameLen = read16(26)
            let extraLen = read16(28)
            let nameStart = i + 30
            let nameEnd = nameStart + nameLen
            guard nameEnd <= data.endIndex else { throw ReadError.truncated }
            let name = String(decoding: data[nameStart..<nameEnd], as: UTF8.self)
            let dataStart = nameEnd + extraLen
            let dataEnd = dataStart + compSize
            guard dataEnd <= data.endIndex else { throw ReadError.truncated }
            guard method == 0 else { throw ReadError.unsupportedMethod }
            result[name] = Data(data[dataStart..<dataEnd])
            i = dataEnd
        }
        return result
    }
}
