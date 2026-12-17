import Foundation

struct TrackColor: Equatable {
    var red: Int = 255
    var green: Int = 0
    var blue: Int = 0
}

struct Lyric: Equatable {
    /// 1-based measure number where the lyrics start.
    var from: Int = 1
    /// One entry per line of lyric text.
    var lines: [String] = []
}

/// One instrument track of a song.
struct Track: Identifiable, Equatable {
    var id = UUID()
    var name: String = ""
    var channelId: Int = 1
    /// Transposition in semitones (TuxGuitar "offset", used like a capo).
    var offset: Int = 0
    var color = TrackColor()
    /// MIDI pitch of each open string. Index 0 is string 1 (highest pitch).
    var tuning: [Int] = []
    var lyric: Lyric? = nil
    var measures: [Measure] = []
    var maxFret: Int? = nil
    var isPercussion: Bool = false
    var isSolo = false
    var isMuted = false

    var stringCount: Int { tuning.count }

    /// Returns the MIDI pitch of an open string, 1-based like the file formats.
    func openStringPitch(_ string: Int) -> Int? {
        let index = string - 1
        guard index >= 0, index < tuning.count else { return nil }
        return tuning[index]
    }

    /// Display name for the tuning, e.g. "E A D G B E".
    var tuningName: String {
        tuning.map { NoteNames.name(for: $0) }.joined(separator: " ")
    }
}

enum NoteNames {
    static let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    static func name(for midi: Int) -> String {
        guard midi >= 0 else { return "?" }
        return names[midi % 12] + octaveSuffix(for: midi)
    }

    static func pitchClass(for midi: Int) -> String {
        guard midi >= 0 else { return "?" }
        return names[midi % 12]
    }

    private static func octaveSuffix(for midi: Int) -> String {
        // MIDI 60 is C4.
        String(midi / 12 - 1)
    }
}
