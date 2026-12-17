import Foundation

/// Dispatches a file to the right format reader.
enum SongImporter {
    enum ImportError: LocalizedError {
        case unrecognizedFormat

        var errorDescription: String? {
            switch self {
            case .unrecognizedFormat:
                return "Unrecognized file format. Supported: .tg, .gp3, .gp4, .gp5, .gpx."
            }
        }
    }

    static func read(data: Data, fileExtension: String) throws -> Song {
        switch fileExtension.lowercased() {
        case "tg":
            return try TGReader.read(data: data)
        case "gpx":
            return try GPXReader.read(data: data)
        case "gp3", "gp4", "gp5", "gp":
            return try GPReader.read(data: data)
        default:
            return try sniff(data: data)
        }
    }

    static func read(url: URL) throws -> Song {
        let data = try Data(contentsOf: url)
        return try read(data: data, fileExtension: url.pathExtension)
    }

    /// Content sniffing for files without a useful extension.
    private static func sniff(data: Data) throws -> Song {
        let prefix = [UInt8](data.prefix(64))
        let text = String(decoding: prefix, as: UTF8.self)

        if text.hasPrefix("BCFZ") || text.hasPrefix("BCFS") {
            return try GPXReader.read(data: data)
        }
        if prefix.count >= 2, prefix[0] == 0x50, prefix[1] == 0x4B { // "PK" ZIP
            do {
                return try TGReader.read(data: data)
            } catch {
                return try GPXReader.read(data: data)
            }
        }
        if text.uppercased().contains("GUITAR PRO") {
            return try GPReader.read(data: data)
        }
        throw ImportError.unrecognizedFormat
    }
}
