import Foundation

/// Where a song was loaded from.
enum SourceFormat: String, Equatable {
    case tuxGuitar = "TuxGuitar (.tg)"
    case guitarProX = "Guitar Pro X (.gpx)"
    case guitarPro5 = "Guitar Pro 5 (.gp5)"
    case guitarPro4 = "Guitar Pro 4 (.gp4)"
    case guitarPro3 = "Guitar Pro 3 (.gp3)"
    case unknown = "Unknown"

    var isGuitarPro: Bool {
        switch self {
        case .guitarProX, .guitarPro5, .guitarPro4, .guitarPro3: return true
        default: return false
        }
    }
}

/// A complete tablature song, independent of the file format it came from.
struct Song: Identifiable, Equatable {
    var id = UUID()
    var name: String = ""
    var artist: String = ""
    var album: String = ""
    var author: String = ""
    var date: String = ""
    var copyright: String = ""
    var writer: String = ""
    var transcriber: String = ""
    var comments: String = ""
    var channels: [Channel] = []
    var measureHeaders: [MeasureHeader] = []
    var tracks: [Track] = []
    var sourceFormat: SourceFormat = .unknown

    /// Tempo of the first measure, in quarter notes per minute.
    var initialTempo: Int { measureHeaders.first?.tempo.quarterBPM ?? 120 }

    var isEmpty: Bool { tracks.isEmpty || tracks.allSatisfy { $0.measures.isEmpty } }
}

/// A MIDI channel definition shared by one or more tracks.
struct Channel: Identifiable, Equatable {
    var id: Int
    var bank: Int = 0
    var program: Int = 0
    var volume: Int = 127
    var balance: Int = 64
    var chorus: Int = 0
    var reverb: Int = 0
    var phaser: Int = 0
    var tremolo: Int = 0
    var name: String = ""
    var parameters: [String: String] = [:]

    /// General MIDI drum channel.
    var isPercussion: Bool { bank == 128 }
}
