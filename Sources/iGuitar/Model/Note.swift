import Foundation

enum HarmonicType: String, Equatable {
    case natural = "N.H"
    case artificial = "A.H"
    case tap = "T.H"
    case pinch = "P.H"
    case semi = "S.H"
}

struct Harmonic: Equatable {
    var type: HarmonicType = .natural
    /// Format-specific harmonic node/fret data.
    var data: Int = 0
}

struct BendPoint: Equatable {
    /// Position in the bend, 0...12.
    var position: Int
    /// Bend value, 0...12 (quarter tones).
    var value: Int
}

struct GraceNote: Equatable {
    var fret: Int = 0
    var duration: Int = 16
    var dynamic: Int = 0
    var transition: GraceTransition = .none
    var isOnBeat: Bool = false
    var isDead: Bool = false
}

enum GraceTransition: String, Equatable {
    case none
    case slide
    case bend
    case hammer
}

struct Trill: Equatable {
    var fret: Int = 0
    var duration: Int = 8
}

struct TremoloPicking: Equatable {
    var duration: Int = 8
}

/// All note techniques stored by the file formats.
struct NoteEffects: Equatable {
    var vibrato = false
    var isDead = false
    var isSlide = false
    var isHammer = false
    var isGhost = false
    var isAccentuated = false
    var isHeavyAccentuated = false
    var isPalmMute = false
    var isStaccato = false
    var isTapping = false
    var isSlapping = false
    var isPopping = false
    var isFadeIn = false
    var isLetRing = false
    var bendPoints: [BendPoint] = []
    var tremoloBarPoints: [BendPoint] = []
    var harmonic: Harmonic? = nil
    var grace: GraceNote? = nil
    var trill: Trill? = nil
    var tremoloPicking: TremoloPicking? = nil
    var alternateEnharmonic = false
}

/// A single note: a fret on a string.
struct Note: Identifiable, Equatable {
    var id = UUID()
    /// 1-based string number, 1 = highest-pitched string.
    var string: Int = 1
    var fret: Int = 0
    var velocity: Int = 95
    /// True when this note continues a previous one (tie).
    var isTiedNote = false
    var effects = NoteEffects()

    /// Sounds one octave up when tapped/pinch harmonics are used.
    var isHarmonic: Bool { effects.harmonic != nil }
}
