import Foundation

enum Direction: String, Equatable {
    case up
    case down
}

/// Beat-level strumming/brush stroke.
struct Stroke: Equatable {
    var direction: Direction = .down
    var value: Int = 1
}

enum PickStroke: String, Equatable {
    case up
    case down
}

/// A chord diagram attached to a beat.
struct Chord: Equatable {
    var name: String = ""
    var firstFret: Int = 1
    /// Fret per string, index 0 = string 1. Empty string means not played.
    var strings: [String] = []
}

/// One voice (layer) of a beat. TuxGuitar and Guitar Pro support two voices per beat.
struct Voice: Equatable {
    var direction: Direction? = nil
    var isEmpty: Bool = false
    var duration = Duration()
    var notes: [Note] = []
}

/// A rhythmic position in a measure holding up to two voices.
struct Beat: Identifiable, Equatable {
    var id = UUID()
    /// Offset from the start of the measure, in playback ticks (PPQ 960).
    var start: Int = 0
    var voices: [Voice] = []
    var stroke: Stroke? = nil
    var pickStroke: PickStroke? = nil
    var chord: Chord? = nil
    var text: String? = nil

    var primaryVoice: Voice? { voices.first }

    /// Rhythm used for layout: the first voice that actually has notes.
    var displayDuration: Duration {
        for voice in voices where !voice.notes.isEmpty {
            return voice.duration
        }
        return voices.first?.duration ?? Duration()
    }

    var hasNotes: Bool { voices.contains { !$0.notes.isEmpty } }

    var noteCount: Int { voices.reduce(0) { $0 + $1.notes.count } }
}
