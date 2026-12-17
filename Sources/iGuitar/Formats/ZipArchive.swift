import Foundation
#if canImport(Compression)
import Compression
#endif

/// Minimal read-only ZIP archive support (stored + deflate entries).
/// Enough for TuxGuitar `.tg` (ZIP with version.txt/content.xml) and `.gpx` files.
struct ZipArchive {
    enum ZipError: LocalizedError {
        case invalidArchive
        case unsupportedCompression(Int)
        case corruptEntry(String)
        case zip64Unsupported

        var errorDescription: String? {
            switch self {
            case .invalidArchive: return "Not a valid ZIP archive."
            case .unsupportedCompression(let method): return "Unsupported ZIP compression method \(method)."
            case .corruptEntry(let name): return "Corrupt ZIP entry: \(name)."
            case .zip64Unsupported: return "ZIP64 archives are not supported."
            }
        }
    }

    private(set) var entries: [String: Data] = [:]

    init(data: Data) throws {
        let bytes = [UInt8](data)
        guard let eocd = Self.findEndOfCentralDirectory(bytes) else {
            throw ZipError.invalidArchive
        }
        let entryCount = Int(Self.u16(bytes, eocd + 10))
        let centralOffset = Int(Self.u32(bytes, eocd + 16))
        if entryCount == 0xFFFF || centralOffset == 0xFFFF_FFFF {
            throw ZipError.zip64Unsupported
        }

        var offset = centralOffset
        for _ in 0..<entryCount {
            guard offset + 46 <= bytes.count, Self.u32(bytes, offset) == 0x0201_4B50 else {
                throw ZipError.invalidArchive
            }
            let flags = Self.u16(bytes, offset + 8)
            let method = Int(Self.u16(bytes, offset + 10))
            let compressedSize = Int(Self.u32(bytes, offset + 20))
            let uncompressedSize = Int(Self.u32(bytes, offset + 24))
            let nameLength = Int(Self.u16(bytes, offset + 28))
            let extraLength = Int(Self.u16(bytes, offset + 30))
            let commentLength = Int(Self.u16(bytes, offset + 32))
            let localOffset = Int(Self.u32(bytes, offset + 42))

            let nameStart = offset + 46
            guard nameStart + nameLength <= bytes.count else { throw ZipError.invalidArchive }
            let nameBytes = Array(bytes[nameStart..<(nameStart + nameLength)])
            let name = String(decoding: nameBytes, as: UTF8.self)

            // Data descriptor flag: sizes may live after the data; the central
            // directory still has correct sizes, so we only need the local header
            // to locate the start of the payload.
            guard localOffset + 30 <= bytes.count, Self.u32(bytes, localOffset) == 0x0403_4B50 else {
                throw ZipError.invalidArchive
            }
            let localNameLength = Int(Self.u16(bytes, localOffset + 26))
            let localExtraLength = Int(Self.u16(bytes, localOffset + 28))
            let dataStart = localOffset + 30 + localNameLength + localExtraLength
            guard dataStart + compressedSize <= bytes.count else {
                throw ZipError.corruptEntry(name)
            }
            let payload = Data(bytes[dataStart..<(dataStart + compressedSize)])

            let result: Data
            switch method {
            case 0:
                result = payload
            case 8:
                result = try Self.inflateRaw(payload, expectedSize: uncompressedSize, name: name)
            default:
                throw ZipError.unsupportedCompression(method)
            }
            if !name.hasSuffix("/") {
                entries[name] = result
            }
            _ = flags
            offset = nameStart + nameLength + extraLength + commentLength
        }
    }

    init(url: URL) throws {
        try self.init(data: Data(contentsOf: url))
    }

    func data(for name: String) -> Data? { entries[name] }

    /// Case-insensitive lookup, useful across format variants.
    func data(matching name: String) -> Data? {
        if let exact = entries[name] { return exact }
        let lower = name.lowercased()
        for (key, value) in entries where key.lowercased() == lower {
            return value
        }
        return nil
    }

    var fileNames: [String] { Array(entries.keys).sorted() }

    // MARK: - Helpers

    private static func findEndOfCentralDirectory(_ bytes: [UInt8]) -> Int? {
        guard bytes.count >= 22 else { return nil }
        let minimum = max(0, bytes.count - 22 - 65_535)
        var index = bytes.count - 22
        while index >= minimum {
            if u32(bytes, index) == 0x0605_4B50 { return index }
            index -= 1
        }
        return nil
    }

    private static func inflateRaw(_ input: Data, expectedSize: Int, name: String) throws -> Data {
#if canImport(Compression)
        if expectedSize == 0 { return Data() }
        if input.isEmpty { throw ZipError.corruptEntry(name) }
        var output = Data(count: expectedSize)
        let decoded = output.withUnsafeMutableBytes { outBuffer -> Int in
            input.withUnsafeBytes { inBuffer -> Int in
                guard let outBase = outBuffer.bindMemory(to: UInt8.self).baseAddress,
                      let inBase = inBuffer.bindMemory(to: UInt8.self).baseAddress else {
                    return 0
                }
                return compression_decode_buffer(
                    outBase, expectedSize,
                    inBase, input.count,
                    nil, COMPRESSION_ZLIB
                )
            }
        }
        guard decoded == expectedSize else { throw ZipError.corruptEntry(name) }
        return output
#else
        // Deflate decoding needs Apple's Compression framework; on other
        // platforms the archive cannot be inflated.
        throw ZipError.unsupportedCompression(8)
#endif
    }

    private static func u16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        guard offset + 1 < bytes.count else { return 0 }
        return UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func u32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        guard offset + 3 < bytes.count else { return 0 }
        return UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }
}
