import Foundation

/// Opens a `.gpx` container. Guitar Pro 6 files are BCFZ-compressed BCFS file
/// systems; some exports are plain ZIP archives. All are handled here.
struct GPXContainer {
    enum ContainerError: LocalizedError {
        case unsupported
        case corrupt(String)
        case truncated
        case tooLarge

        var errorDescription: String? {
            switch self {
            case .unsupported: return "Unsupported GPX container format."
            case .corrupt(let detail): return "Corrupt GPX container: \(detail)."
            case .truncated: return "The GPX container ends unexpectedly."
            case .tooLarge: return "The GPX container is too large to open."
            }
        }
    }

    private(set) var files: [String: Data] = [:]

    init(data: Data) throws {
        let bytes = [UInt8](data.prefix(4))
        let magic = String(decoding: bytes, as: UTF8.self)
        switch magic {
        case "BCFZ":
            let raw = try Self.decompressBCFZ(data)
            files = try Self.readBCFS(raw)
        case "BCFS":
            files = try Self.readBCFS(data)
        default:
            let zip = try ZipArchive(data: data)
            files = zip.entries
        }
    }

    /// Finds a file by case-insensitive name suffix, e.g. "score.gpif".
    func file(named name: String) -> Data? {
        let target = name.lowercased()
        for (key, value) in files where key.lowercased() == target || key.lowercased().hasSuffix("/" + target) {
            return value
        }
        return nil
    }

    // MARK: - BCFZ decompression

    private static func decompressBCFZ(_ data: Data) throws -> Data {
        guard data.count > 8 else { throw ContainerError.corrupt("truncated BCFZ header") }
        let bytes = [UInt8](data)
        let maxSize = 256 * 1024 * 1024

        var reader = BitReader(bytes: Array(bytes[4...]))
        let expectedLength = reader.readUInt32LE()
        guard expectedLength >= 0, expectedLength <= maxSize else { throw ContainerError.tooLarge }

        var output: [UInt8] = []
        output.reserveCapacity(expectedLength)

        while output.count < expectedLength {
            do {
                let flag = try reader.readBit()
                if flag == 1 {
                    let wordSize = try reader.readBits(4)
                    guard wordSize > 0 else { throw ContainerError.corrupt("zero word size") }
                    let offset = try reader.readBitsReversed(wordSize)
                    let size = try reader.readBitsReversed(wordSize)
                    let sourcePosition = output.count - offset
                    guard sourcePosition >= 0 else { throw ContainerError.corrupt("back-reference out of range") }
                    let toRead = min(offset, size)
                    guard sourcePosition + toRead <= output.count else {
                        throw ContainerError.corrupt("back-reference overrun")
                    }
                    output.append(contentsOf: output[sourcePosition..<(sourcePosition + toRead)])
                } else {
                    let size = try reader.readBitsReversed(2)
                    for _ in 0..<size {
                        output.append(UInt8(try reader.readByte() & 0xFF))
                    }
                }
            } catch ContainerError.truncated {
                // Guitar Pro's own files sometimes end a few bits early;
                // like the reference implementation we keep what we decoded.
                break
            }
        }
        return Data(output)
    }

    // MARK: - BCFS file system

    private static func readBCFS(_ data: Data) throws -> [String: Data] {
        let bytes = [UInt8](data)
        var payload = bytes
        if payload.count >= 4, String(decoding: payload.prefix(4), as: UTF8.self) == "BCFS" {
            payload = Array(payload.dropFirst(4))
        }
        let sectorSize = 0x1000
        var files: [String: Data] = [:]
        var offset = sectorSize

        func i32(at index: Int) -> Int? {
            guard index + 3 < payload.count else { return nil }
            let value = UInt32(payload[index])
                | (UInt32(payload[index + 1]) << 8)
                | (UInt32(payload[index + 2]) << 16)
                | (UInt32(payload[index + 3]) << 24)
            return Int(Int32(bitPattern: value))
        }

        while offset + 3 < payload.count {
            let entryType = i32(at: offset) ?? 0
            if entryType == 2 {
                let nameStart = offset + 0x04
                var nameBytes: [UInt8] = []
                var nameIndex = 0
                while nameIndex < 127, nameStart + nameIndex < payload.count {
                    let byte = payload[nameStart + nameIndex]
                    if byte == 0 { break }
                    nameBytes.append(byte)
                    nameIndex += 1
                }
                let fileName = String(decoding: nameBytes, as: UTF8.self)
                let fileSize = i32(at: offset + 0x8C) ?? 0
                guard fileSize >= 0, fileSize <= payload.count else {
                    throw ContainerError.corrupt("invalid file size for \(fileName)")
                }

                var fileData: [UInt8] = []
                fileData.reserveCapacity(fileSize)
                let dataPointerOffset = offset + 0x94
                var sectorCount = 0
                while true {
                    let pointerOffset = dataPointerOffset + 4 * sectorCount
                    sectorCount += 1
                    guard let sector = i32(at: pointerOffset) else {
                        throw ContainerError.corrupt("unterminated sector list for \(fileName)")
                    }
                    if sector == 0 { break }
                    let sectorOffset = sector * sectorSize
                    guard sector >= 0, sectorOffset < payload.count else {
                        throw ContainerError.corrupt("sector \(sector) outside container")
                    }
                    offset = max(offset, sectorOffset)
                    if fileData.count < fileSize {
                        let available = min(sectorSize, payload.count - sectorOffset)
                        fileData.append(contentsOf: payload[sectorOffset..<(sectorOffset + available)])
                    }
                }
                files[fileName] = Data(fileData.prefix(fileSize))
            }
            offset += sectorSize
        }
        return files
    }
}

/// Reads bits most-significant-bit first within each byte, like alphaTab's BitReader.
private struct BitReader {
    let bytes: [UInt8]
    var byteIndex = 0
    var bitIndex = 0

    mutating func readBit() throws -> Int {
        if bitIndex >= 8 {
            byteIndex += 1
            bitIndex = 0
        }
        guard byteIndex < bytes.count else {
            throw GPXContainer.ContainerError.truncated
        }
        let bit = (Int(bytes[byteIndex]) >> (7 - bitIndex)) & 1
        bitIndex += 1
        return bit
    }

    mutating func readBits(_ count: Int) throws -> Int {
        var value = 0
        var index = count - 1
        while index >= 0 {
            value |= try readBit() << index
            index -= 1
        }
        return value
    }

    mutating func readBitsReversed(_ count: Int) throws -> Int {
        var value = 0
        for index in 0..<count {
            value |= try readBit() << index
        }
        return value
    }

    mutating func readByte() throws -> Int {
        try readBits(8)
    }

    mutating func readUInt32LE() -> Int {
        let first = (try? readByte()) ?? 0
        let second = (try? readByte()) ?? 0
        let third = (try? readByte()) ?? 0
        let fourth = (try? readByte()) ?? 0
        return Int(UInt32(first) | (UInt32(second) << 8) | (UInt32(third) << 16) | (UInt32(fourth) << 24))
    }
}
