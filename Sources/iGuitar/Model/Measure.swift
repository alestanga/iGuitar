import Foundation

enum Clef: String, Equatable {
    case treble
    case bass
    case tenor
    case alto
}

/// One measure of one track.
struct Measure: Identifiable, Equatable {
    var id = UUID()
    /// 1-based measure number, matching `MeasureHeader.id`.
    var number: Int = 1
    var clef: Clef = .treble
    var keySignature = KeySignature()
    /// Absolute position of the measure start, in playback ticks (PPQ 960).
    var startTick: Int = 0
    var beats: [Beat] = []

    /// Beats that carry actual notes (non-empty voices).
    var soundingBeats: [Beat] { beats.filter { $0.hasNotes } }
}
