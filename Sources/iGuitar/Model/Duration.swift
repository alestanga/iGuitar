import Foundation

/// A tuplet (e.g. triplet): `enters` notes in the time of `times` normal notes.
struct Tuplet: Equatable {
    var enters: Int = 1
    var times: Int = 1

    var factor: Double { enters == 0 ? 1 : Double(times) / Double(enters) }
}

/// Note duration. `value` is the note value denominator: 1 = whole, 2 = half, 4 = quarter...
struct Duration: Equatable {
    var value: Int = 4
    var dots: Int = 0
    var tuplet: Tuplet? = nil

    /// Length in whole notes (1.0 = a whole note).
    var fractionOfWhole: Double {
        let base = 1.0 / Double(max(1, value))
        let dottedFactor = 2.0 - 1.0 / pow(2.0, Double(dots))
        return base * dottedFactor * (tuplet?.factor ?? 1.0)
    }

    /// Length in playback ticks at PPQ 960 (a whole note is 3840 ticks).
    var ticks: Int {
        max(1, Int((fractionOfWhole * Double(Timing.ticksPerWhole)).rounded()))
    }

    var isDotted: Bool { dots > 0 }

    var name: String {
        switch value {
        case 1: return "whole"
        case 2: return "half"
        case 4: return "quarter"
        case 8: return "eighth"
        case 16: return "16th"
        case 32: return "32nd"
        case 64: return "64th"
        default: return "1/\(value)"
        }
    }

    /// The plain note value without dots or tuplets, used for glyph selection.
    var baseGlyph: String {
        switch value {
        case 1: return "w"
        case 2: return "h"
        case 4: return "q"
        case 8: return "8"
        case 16: return "16"
        case 32: return "32"
        case 64: return "64"
        default: return "q"
        }
    }
}

/// Shared timing constants. Playback uses 960 ticks per quarter note.
enum Timing {
    static let ticksPerQuarter = 960
    static let ticksPerWhole = ticksPerQuarter * 4
    /// TuxGuitar stores 2,882,880 units per quarter note.
    static let tuxGuitarTicksPerQuarter = 2_882_880
    static let tuxGuitarToPlayback = Double(ticksPerQuarter) / Double(tuxGuitarTicksPerQuarter)
}
