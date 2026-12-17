import Foundation

struct TimeSignature: Equatable {
    var numerator: Int = 4
    var denominator: Int = 4

    /// Length of one measure in whole notes.
    var measureFraction: Double { Double(numerator) / Double(denominator) }
}

struct Tempo: Equatable {
    /// Beats per minute, counted in `base` note values.
    var value: Int = 120
    /// Note value the tempo is counted in (4 = quarter note).
    var base: Int = 4
    var isDotted: Bool = false

    /// Tempo expressed in quarter notes per minute, which is what playback uses.
    var quarterBPM: Int {
        let factor = Double(base) / 4.0
        let dotted: Double = isDotted ? 1.5 : 1.0
        return max(1, Int((Double(value) * factor / dotted).rounded()))
    }
}

struct Marker: Equatable {
    var name: String
    var red: Int = 0
    var green: Int = 0
    var blue: Int = 0
}

enum TripletFeel: String, Equatable {
    case none
    case eighth
    case sixteenth
}

/// One measure shared by every track: timing, tempo, repeats and markers.
struct MeasureHeader: Identifiable, Equatable {
    var id: Int          // 1-based measure number
    var timeSignature = TimeSignature()
    var tempo = Tempo()
    var repeatOpen = false
    var repeatClose: Int? = nil      // number of repeats after repeatOpen
    var repeatAlternatives: [Int] = [] // alternative endings (1-based)
    var marker: Marker? = nil
    var tripletFeel: TripletFeel = .none
    var lineBreak = false
    var keySignature = KeySignature()

    /// Length of the measure in whole notes.
    var lengthFraction: Double { timeSignature.measureFraction }
}

/// Key signature as stored in TuxGuitar/Guitar Pro: number of accidentals.
/// Values 0...7 are sharps, 8...14 are flats (value - 7 flats).
struct KeySignature: Equatable {
    var accidentals: Int = 0

    var isFlat: Bool { accidentals > 7 }
    var count: Int { accidentals > 7 ? accidentals - 7 : accidentals }

    var name: String {
        let sharps = ["C", "G", "D", "A", "E", "B", "F#", "C#"]
        let flats = ["C", "F", "Bb", "Eb", "Ab", "Db", "Gb", "Cb"]
        let index = min(accidentals, 14)
        return isFlat ? flats[max(0, index - 7)] : sharps[min(7, index)]
    }
}
