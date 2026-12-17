import Foundation

/// Reads Guitar Pro 3, 4 and 5 binary files (.gp3/.gp4/.gp5).
///
/// The layout is a sequential binary stream: song info, MIDI channels, measure
/// headers, track definitions, then measures in time-wise order (measure by
/// measure, track by track). The reader derives the format version from the
/// file header itself, not from the file extension.
enum GPReader {
    enum GPError: LocalizedError {
        case truncated
        case badVersion(String)
        case clipboardUnsupported
        case badStringLength(Int)

        var errorDescription: String? {
            switch self {
            case .truncated: return "The Guitar Pro file is truncated or corrupt."
            case .badVersion(let v): return "Unsupported Guitar Pro version: \(v)."
            case .clipboardUnsupported: return "Guitar Pro clipboard files are not songs."
            case .badStringLength(let n): return "Invalid string length \(n) in Guitar Pro file."
            }
        }
    }

    static func read(data: Data) throws -> Song {
        let stream = GPStream(bytes: [UInt8](data))
        return try stream.readSong()
    }
}

/// Sequential little-endian byte stream with Guitar Pro helpers.
final class GPStream {
    private let bytes: [UInt8]
    private var offset = 0

    private var majorVersion = 3
    private var minorVersion = 0
    private var versionString = ""

    private var isAfter50: Bool { majorVersion > 5 || (majorVersion == 5 && minorVersion > 0) }
    private var isExactly50: Bool { majorVersion == 5 && minorVersion == 0 }

    // Song being built
    private var song = Song()
    private var headers: [MeasureHeader] = []
    private var repeatMasks: [Int] = []
    private var tracks: [Track] = []
    private var gpChannels: [Channel] = []
    private var initialTempo = 120
    private var tripletFeel: TripletFeel = .none
    private var tempoChanges: [(measureIndex: Int, bpm: Int)] = []
    private var measureStartTicks: [Int] = []
    private var gpMeasureStarts: [Int] = []

    init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    // MARK: - Primitives

    private var remaining: Int { bytes.count - offset }

    private func readBytes(_ count: Int) throws -> ArraySlice<UInt8> {
        guard count >= 0, offset + count <= bytes.count else { throw GPReader.GPError.truncated }
        let slice = bytes[offset..<(offset + count)]
        offset += count
        return slice
    }

    private func readU8() throws -> Int {
        let slice = try readBytes(1)
        return Int(slice[slice.startIndex])
    }

    private func readI8() throws -> Int {
        Int(Int8(bitPattern: UInt8(try readU8())))
    }

    private func readBool() throws -> Bool {
        try readU8() != 0
    }

    private func readI16() throws -> Int {
        let slice = try readBytes(2)
        let value = UInt16(slice[slice.startIndex]) | (UInt16(slice[slice.startIndex + 1]) << 8)
        return Int(Int16(bitPattern: value))
    }

    private func readI32() throws -> Int {
        let slice = try readBytes(4)
        let base = slice.startIndex
        let value = UInt32(slice[base])
            | (UInt32(slice[base + 1]) << 8)
            | (UInt32(slice[base + 2]) << 16)
            | (UInt32(slice[base + 3]) << 24)
        return Int(Int32(bitPattern: value))
    }

    private func readF64() throws -> Double {
        let slice = try readBytes(8)
        let base = slice.startIndex
        var bits: UInt64 = 0
        for index in 0..<8 {
            bits |= UInt64(slice[base + index]) << (8 * UInt64(index))
        }
        return Double(bitPattern: bits)
    }

    private func skip(_ count: Int) throws {
        _ = try readBytes(count)
    }

    private func decode(_ slice: ArraySlice<UInt8>) -> String {
        let data = Data(slice)
        if let string = String(data: data, encoding: .utf8) { return string }
        if let string = String(data: data, encoding: .windowsCP1252) { return string }
        return String(decoding: data, as: UTF8.self)
    }

    private func readByteSizeString(_ count: Int) throws -> String {
        guard count >= 0 else { throw GPReader.GPError.badStringLength(count) }
        let size = try readU8()
        let raw = try readBytes(count)
        return decode(raw.prefix(max(0, min(size, raw.count))))
    }

    private func readIntSizeString() throws -> String {
        let count = try readI32()
        guard count >= 0 else { throw GPReader.GPError.badStringLength(count) }
        return decode(try readBytes(count))
    }

    private func readIntByteSizeString() throws -> String {
        let count = try readI32()
        if count <= 0 { return "" }
        return try readByteSizeString(count - 1)
    }

    private func readColor() throws -> TrackColor {
        let red = try readU8()
        let green = try readU8()
        let blue = try readU8()
        try skip(1)
        return TrackColor(red: red, green: green, blue: blue)
    }

    // MARK: - Song entry point

    func readSong() throws -> Song {
        try readVersion()

        if versionString.uppercased().hasPrefix("CLIPBOARD") {
            throw GPReader.GPError.clipboardUnsupported
        }

        if majorVersion >= 5 {
            try readInfo(gp5: true)
            try readLyrics()
            try readRSEMasterEffect()
            try readPageSetup()
            _ = try readIntByteSizeString()          // tempo name
            initialTempo = try readI32()
            if isAfter50 { _ = try readBool() }       // hide tempo
            _ = try readI8()                         // key
            _ = try readI32()                        // octave
        } else if majorVersion == 4 {
            try readInfo(gp5: false)
            let feel = try readBool()                // triplet feel
            tripletFeel = feel ? .eighth : .none
            try readLyrics()
            initialTempo = try readI32()
            _ = try readI32()                        // key
            _ = try readI8()                         // octave
        } else {
            try readInfo(gp5: false)
            let feel = try readBool()
            tripletFeel = feel ? .eighth : .none
            initialTempo = try readI32()
            _ = try readI32()                        // key
        }

        try readMidiChannels()

        if majorVersion >= 5 {
            try skip(19 * 2)                         // direction signs
            _ = try readI32()                        // master reverb
        }

        let measureCount = try readI32()
        let trackCount = try readI32()
        guard measureCount >= 1, trackCount >= 1 else { throw GPReader.GPError.truncated }

        try readMeasureHeaders(count: measureCount)
        try readTracks(count: trackCount)
        try readMeasures()

        song.measureHeaders = headers
        song.tracks = tracks
        song.sourceFormat = majorVersion >= 5 ? .guitarPro5
            : (majorVersion == 4 ? .guitarPro4 : .guitarPro3)
        song.channels = gpChannels
        applyTempoChanges()
        return song
    }

    private func readVersion() throws {
        versionString = try readByteSizeString(30)
        let pattern = try NSRegularExpression(pattern: "v(\\d+)\\.(\\d+)", options: [.caseInsensitive])
        let range = NSRange(versionString.startIndex..., in: versionString)
        if let match = pattern.firstMatch(in: versionString, options: [], range: range),
           let majorRange = Range(match.range(at: 1), in: versionString),
           let minorRange = Range(match.range(at: 2), in: versionString) {
            majorVersion = Int(versionString[majorRange]) ?? 3
            minorVersion = Int(versionString[minorRange]) ?? 0
        } else {
            throw GPReader.GPError.badVersion(versionString)
        }
        guard majorVersion >= 3 && majorVersion <= 5 else {
            throw GPReader.GPError.badVersion(versionString)
        }
    }

    private func readInfo(gp5: Bool) throws {
        song.name = try readIntByteSizeString()
        song.album = ""
        let subtitle = try readIntByteSizeString()
        song.artist = try readIntByteSizeString()
        song.album = try readIntByteSizeString()
        song.writer = try readIntByteSizeString()      // words / lyricist
        if gp5 {
            song.author = try readIntByteSizeString()  // music / composer
        } else {
            song.author = song.writer
        }
        song.copyright = try readIntByteSizeString()
        song.transcriber = try readIntByteSizeString()
        let instructions = try readIntByteSizeString()

        let noticeCount = try readI32()
        var notice: [String] = []
        if noticeCount > 0 && noticeCount < 10_000 {
            for _ in 0..<noticeCount { notice.append(try readIntByteSizeString()) }
        }
        var comments = [instructions]
        comments.append(contentsOf: notice)
        comments.append(subtitle)
        song.comments = comments.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private func readLyrics() throws {
        _ = try readI32()  // track choice
        for _ in 0..<5 {
            _ = try readI32()              // starting measure
            _ = try readIntSizeString()    // lyric line
        }
    }

    private func readRSEMasterEffect() throws {
        guard isAfter50 else { return }
        _ = try readI32()   // master volume
        _ = try readI32()   // reserved
        try skip(11)        // 10-band equalizer + gain
    }

    private func readPageSetup() throws {
        try skip(2 * 4 + 4 * 4)  // page size + margins
        _ = try readI32()       // score size proportion
        _ = try readI16()       // header/footer elements
        for _ in 0..<10 { _ = try readIntByteSizeString() }
    }

    private func readMidiChannels() throws {
        gpChannels = []
        for index in 0..<64 {
            var instrument = try readI32()
            if index == 9 && instrument == -1 { instrument = 0 }
            let volume = try readI8()
            let balance = try readI8()
            let chorus = try readI8()
            let reverb = try readI8()
            let phaser = try readI8()
            let tremolo = try readI8()
            try skip(2)
            var channel = Channel(id: index + 1)
            channel.program = max(0, instrument)
            channel.bank = index == 9 ? 128 : 0
            channel.name = index == 9 ? "Drums" : "Channel \(index + 1)"
            channel.volume = clamp(volume * 8 - 1, 0, 127)
            channel.balance = clamp(balance * 8 - 1, 0, 127)
            channel.chorus = clamp(chorus * 8 - 1, 0, 127)
            channel.reverb = clamp(reverb * 8 - 1, 0, 127)
            channel.phaser = clamp(phaser * 8 - 1, 0, 127)
            channel.tremolo = clamp(tremolo * 8 - 1, 0, 127)
            gpChannels.append(channel)
        }
    }

    private func clamp(_ value: Int, _ low: Int, _ high: Int) -> Int {
        min(max(value, low), high)
    }

    // MARK: - Measure headers

    private func readMeasureHeaders(count: Int) throws {
        var previous: MeasureHeader?
        var keyAccidentals = 0
        for number in 1...count {
            var header = MeasureHeader(id: number)
            header.tempo = Tempo(value: initialTempo)
            header.tripletFeel = tripletFeel

            if majorVersion >= 5 && previous != nil { try skip(1) }

            let flags = try readU8()

            if flags & 0x01 != 0 {
                header.timeSignature.numerator = try readI8()
            } else {
                header.timeSignature.numerator = previous?.timeSignature.numerator ?? 4
            }
            if flags & 0x02 != 0 {
                header.timeSignature.denominator = try readI8()
            } else {
                header.timeSignature.denominator = previous?.timeSignature.denominator ?? 4
            }
            header.repeatOpen = flags & 0x04 != 0
            if flags & 0x08 != 0 {
                header.repeatClose = max(1, try readI8())
            }
            var repeatMask = 0

            if majorVersion >= 5 {
                // GP5 order: marker, key, alternative endings, beams, padding, feel.
                if flags & 0x20 != 0 { header.marker = try readMarker() }
                if flags & 0x40 != 0 {
                    let root = try readI8()
                    _ = try readI8()  // major/minor type
                    keyAccidentals = root >= 0 ? min(14, root) : min(14, 7 + (-root))
                }
                if flags & 0x10 != 0 { repeatMask = try readRepeatAlternative() }
                if flags & 0x03 != 0 { try skip(4) }  // beams
                if flags & 0x10 == 0 { try skip(1) }
                header.tripletFeel = tripletFeelFromRaw(try readU8())
            } else {
                // GP3/GP4 order: alternative endings, marker, key.
                if flags & 0x10 != 0 { repeatMask = try readRepeatAlternative() }
                if flags & 0x20 != 0 { header.marker = try readMarker() }
                if flags & 0x40 != 0 {
                    let root = try readI8()
                    _ = try readI8()
                    keyAccidentals = root >= 0 ? min(14, root) : min(14, 7 + (-root))
                }
            }

            header.repeatAlternatives = alternatives(fromMask: repeatMask)
            repeatMasks.append(repeatMask)
            header.keySignature = KeySignature(accidentals: keyAccidentals)
            headers.append(header)
            previous = header
        }
    }

    private func readRepeatAlternative() throws -> Int {
        let value = try readU8()
        var existing = 0
        for header in headers.reversed() {
            if header.repeatOpen { break }
            if let index = headers.firstIndex(where: { $0.id == header.id }), index < repeatMasks.count {
                existing |= repeatMasks[index]
            }
        }
        return ((1 << value) - 1) ^ existing
    }

    private func alternatives(fromMask mask: Int) -> [Int] {
        (1...8).filter { mask & (1 << ($0 - 1)) != 0 }
    }

    private func tripletFeelFromRaw(_ value: Int) -> TripletFeel {
        switch value {
        case 1: return .eighth
        case 2: return .sixteenth
        default: return .none
        }
    }

    private func readMarker() throws -> Marker {
        let title = try readIntByteSizeString()
        let color = try readColor()
        return Marker(name: title, red: color.red, green: color.green, blue: color.blue)
    }

    // MARK: - Tracks

    private func readTracks(count: Int) throws {
        for number in 1...count {
            try readTrack(number: number)
        }
        if majorVersion >= 5 {
            try skip(isExactly50 ? 2 : 1)
        }
    }

    private func readTrack(number: Int) throws {
        var track = Track()

        if majorVersion >= 5 && (number == 1 || isExactly50) { try skip(1) }

        let flags = try readU8()
        track.isPercussion = flags & 0x01 != 0
        track.name = try readByteSizeString(40)
        let stringCount = try readI32()
        for index in 0..<7 {
            let tuning = try readI32()
            if stringCount > index { track.tuning.append(tuning) }
        }
        _ = try readI32()  // port
        let channelIndex = try readI32() - 1
        _ = try readI32()  // effect channel
        _ = try readI32()  // fret count
        track.offset = try readI32()
        track.color = try readColor()
        track.channelId = channelIndex + 1
        if channelIndex == 9 { track.isPercussion = true }

        if majorVersion >= 5 {
            let flags2 = try readI16()
            _ = flags2
            _ = try readU8()   // auto accentuation
            _ = try readU8()   // bank
            _ = try readU8()   // humanize
            _ = try readI32()  // clef transpose
            _ = try readI32()  // clef transpose secondary
            _ = try readI32()  // unknown
            try skip(12)
            try readRSEInstrument()
            if isAfter50 {
                try skip(4)  // track equalizer
                _ = try readIntByteSizeString()
                _ = try readIntByteSizeString()
            }
        }

        tracks.append(track)
    }

    private func readRSEInstrument() throws {
        _ = try readI32()  // instrument
        _ = try readI32()  // unknown
        _ = try readI32()  // sound bank
        if isExactly50 {
            _ = try readI16()
            try skip(1)
        } else {
            _ = try readI32()
        }
    }

    // MARK: - Measures

    private func readMeasures() throws {
        measureStartTicks = []
        gpMeasureStarts = []
        var start = 0
        var gpStart = Timing.ticksPerQuarter
        for header in headers {
            measureStartTicks.append(start)
            gpMeasureStarts.append(gpStart)
            let length = Int((header.lengthFraction * Double(Timing.ticksPerWhole)).rounded())
            start += length
            gpStart += length
        }

        for index in headers.indices {
            for trackIndex in tracks.indices {
                try readMeasure(measureIndex: index, trackIndex: trackIndex)
            }
        }
    }

    private func readMeasure(measureIndex: Int, trackIndex: Int) throws {
        var measure = Measure(number: measureIndex + 1)
        measure.startTick = measureStartTicks[measureIndex]
        measure.clef = tracks[trackIndex].isPercussion ? .bass : .treble
        if measureIndex < headers.count {
            measure.keySignature = headers[measureIndex].keySignature
        }

        var beats: [Int: Beat] = [:]
        let gpStart = gpMeasureStarts[measureIndex]

        if majorVersion >= 5 {
            for voiceIndex in 0..<2 {
                try readVoice(voiceIndex: voiceIndex, gpStart: gpStart,
                             measureIndex: measureIndex, trackIndex: trackIndex, beats: &beats)
            }
            // Some writers omit the trailing line-break byte at EOF.
            _ = remaining > 0 ? try readU8() : 0
        } else {
            try readVoice(voiceIndex: 0, gpStart: gpStart,
                         measureIndex: measureIndex, trackIndex: trackIndex, beats: &beats)
        }

        measure.beats = beats.values.sorted { $0.start < $1.start }
        tracks[trackIndex].measures.append(measure)
    }

    private func readVoice(voiceIndex: Int, gpStart: Int, measureIndex: Int,
                           trackIndex: Int, beats: inout [Int: Beat]) throws {
        let beatCount = try readI32()
        guard beatCount >= 0 else { throw GPReader.GPError.truncated }
        var start = gpStart
        for _ in 0..<beatCount {
            let durationTicks = try readBeat(
                start: start, voiceIndex: voiceIndex, measureIndex: measureIndex,
                trackIndex: trackIndex, gpStart: gpStart, beats: &beats
            )
            start += durationTicks
        }
    }

    /// Reads one beat and returns the time it consumes.
    private func readBeat(start: Int, voiceIndex: Int, measureIndex: Int, trackIndex: Int,
                          gpStart: Int, beats: inout [Int: Beat]) throws -> Int {
        let flags = try readU8()

        let beatOffset = max(0, start - gpStart)
        var beat = beats[beatOffset] ?? makeEmptyBeat(at: beatOffset)
        while beat.voices.count < 2 {
            var empty = Voice()
            empty.isEmpty = true
            beat.voices.append(empty)
        }

        var status = 1
        if flags & 0x40 != 0 { status = try readU8() }

        let duration = try readDuration(flags: flags)
        beat.voices[voiceIndex].duration = duration

        var noteEffect = NoteEffects()
        if flags & 0x02 != 0 {
            beat.chord = try readChord(stringCount: tracks[trackIndex].stringCount)
        }
        if flags & 0x04 != 0 {
            beat.text = try readIntByteSizeString()
        }
        if flags & 0x08 != 0 {
            noteEffect = try readBeatEffects(noteEffect: noteEffect, beat: &beat)
        }
        if flags & 0x10 != 0 {
            try readMixTableChange(measureIndex: measureIndex)
        }

        try readNotes(beat: &beat, voiceIndex: voiceIndex, noteEffect: noteEffect,
                      measureIndex: measureIndex, trackIndex: trackIndex, beats: beats)

        if majorVersion >= 5 {
            // Beam/display flags: only the optional secondary-beam break byte
            // has data we need to skip.
            let flags2 = try readI16()
            if flags2 & 0x0800 != 0 { _ = try readU8() }
        }

        beats[beatOffset] = beat
        return status == 0 ? 0 : duration.ticks
    }

    private func makeEmptyBeat(at offset: Int) -> Beat {
        var beat = Beat()
        beat.start = offset
        var voice = Voice()
        voice.isEmpty = true
        var second = Voice()
        second.isEmpty = true
        beat.voices = [voice, second]
        return beat
    }

    private func readDuration(flags: Int) throws -> Duration {
        let raw = try readI8()
        let shift = max(0, raw + 2)
        var duration = Duration(value: shift >= 31 ? 4 : 1 << shift)
        duration.dots = flags & 0x01 != 0 ? 1 : 0
        if flags & 0x20 != 0 {
            let enters = try readI32()
            duration.tuplet = tupletMap(enters)
        }
        return duration
    }

    private func tupletMap(_ enters: Int) -> Tuplet? {
        switch enters {
        case 3: return Tuplet(enters: 3, times: 2)
        case 5: return Tuplet(enters: 5, times: 4)
        case 6: return Tuplet(enters: 6, times: 4)
        case 7: return Tuplet(enters: 7, times: 4)
        case 9: return Tuplet(enters: 9, times: 8)
        case 10: return Tuplet(enters: 10, times: 8)
        case 11: return Tuplet(enters: 11, times: 8)
        case 12: return Tuplet(enters: 12, times: 8)
        case 13: return Tuplet(enters: 13, times: 8)
        default: return nil
        }
    }

    // MARK: - Chords

    private func readChord(stringCount: Int) throws -> Chord {
        var chord = Chord()
        let newFormat = try readBool()
        if newFormat {
            if majorVersion >= 4 {
                try readNewChord(&chord)
            } else {
                try readNewChordGP3(&chord)
            }
        } else {
            chord.name = try readIntByteSizeString()
            let firstFret = try readI32()
            chord.firstFret = firstFret
            if firstFret != 0 {
                var strings: [String] = []
                for index in 0..<6 {
                    let fret = try readI32()
                    if index < max(6, stringCount) {
                        strings.append(fret < 0 ? "" : "\(fret)")
                    }
                }
                chord.strings = strings
            }
        }
        return chord
    }

    private func readNewChordGP3(_ chord: inout Chord) throws {
        _ = try readBool()  // sharp
        try skip(3)
        _ = try readI32()  // root
        _ = try readI32()  // type
        _ = try readI32()  // extension
        _ = try readI32()  // bass
        _ = try readI32()  // tonality
        _ = try readBool() // add
        chord.name = try readByteSizeString(22)
        _ = try readI32()  // fifth
        _ = try readI32()  // ninth
        _ = try readI32()  // eleventh
        chord.firstFret = try readI32()
        var strings: [String] = []
        for _ in 0..<6 {
            let fret = try readI32()
            strings.append(fret < 0 ? "" : "\(fret)")
        }
        chord.strings = strings
        _ = try readI32()  // barres count
        for _ in 0..<2 { _ = try readI32() }  // barre frets
        for _ in 0..<2 { _ = try readI32() }  // barre starts
        for _ in 0..<2 { _ = try readI32() }  // barre ends
        for _ in 0..<7 { _ = try readBool() } // omissions
        try skip(1)
    }

    private func readNewChord(_ chord: inout Chord) throws {
        _ = try readBool()  // sharp
        try skip(3)
        _ = try readU8()   // root
        _ = try readU8()   // type
        _ = try readU8()   // extension
        _ = try readI32()  // bass
        _ = try readI32()  // tonality
        _ = try readBool() // add
        chord.name = try readByteSizeString(22)
        _ = try readU8()   // fifth
        _ = try readU8()   // ninth
        _ = try readU8()   // eleventh
        chord.firstFret = try readI32()
        var strings: [String] = []
        for _ in 0..<7 {
            let fret = try readI32()
            strings.append(fret < 0 ? "" : "\(fret)")
        }
        chord.strings = strings
        _ = try readU8()  // barres count
        for _ in 0..<5 { _ = try readU8() }  // barre frets
        for _ in 0..<5 { _ = try readU8() }  // barre starts
        for _ in 0..<5 { _ = try readU8() }  // barre ends
        for _ in 0..<7 { _ = try readBool() } // omissions
        try skip(1)
        for _ in 0..<7 { _ = try readI8() }  // fingerings
        _ = try readBool()  // show
    }

    // MARK: - Beat effects

    private func readBeatEffects(noteEffect: NoteEffects, beat: inout Beat) throws -> NoteEffects {
        var effect = noteEffect
        if majorVersion >= 4 {
            let flags1 = try readU8()
            let flags2 = try readU8()
            if flags1 & 0x01 != 0 { effect.vibrato = true }
            if flags1 & 0x02 != 0 { /* wide vibrato */ }
            if flags1 & 0x10 != 0 { /* fade in */ }
            if flags1 & 0x20 != 0 { _ = try readI8() }  // slap effect
            if flags2 & 0x04 != 0 { _ = try readBend() }  // tremolo bar
            if flags1 & 0x40 != 0 {
                beat.stroke = try readBeatStroke()
            }
            if flags2 & 0x02 != 0 {
                let direction = try readI8()
                beat.pickStroke = direction == 1 ? .up : .down
            }
        } else {
            let flags1 = try readU8()
            if flags1 & 0x01 != 0 { effect.vibrato = true }
            if flags1 & 0x10 != 0 { /* fade in */ }
            if flags1 & 0x20 != 0 {
                let flags2 = try readU8()
                if flags2 == 0 {
                    _ = try readI32()  // tremolo bar value
                } else {
                    _ = try readI32()  // slap effect value
                }
            }
            if flags1 & 0x40 != 0 {
                beat.stroke = try readBeatStroke()
            }
            if flags1 & 0x04 != 0 {
                effect.harmonic = Harmonic(type: .natural, data: 0)
            }
            if flags1 & 0x08 != 0 {
                effect.harmonic = Harmonic(type: .artificial, data: 0)
            }
        }
        return effect
    }

    private func readBeatStroke() throws -> Stroke {
        var strokeDown = try readI8()
        var strokeUp = try readI8()
        if majorVersion >= 5 {
            swap(&strokeDown, &strokeUp)
        }
        if strokeUp > 0 {
            return Stroke(direction: .up, value: strokeValue(strokeUp))
        } else if strokeDown > 0 {
            return Stroke(direction: .down, value: strokeValue(strokeDown))
        }
        return Stroke(direction: .down, value: 8)
    }

    private func strokeValue(_ value: Int) -> Int {
        switch value {
        case 1: return 128
        case 2: return 64
        case 3: return 32
        case 4: return 16
        case 5: return 8
        case 6: return 4
        default: return 64
        }
    }

    private func readBend() throws -> [BendPoint] {
        _ = try readI8()   // bend type
        _ = try readI32()  // bend value
        let pointCount = try readI32()
        var points: [BendPoint] = []
        if pointCount > 0 {
            for _ in 0..<pointCount {
                let position = try readI32()
                let value = try readI32()
                _ = try readBool()  // vibrato
                points.append(BendPoint(position: position, value: value))
            }
        }
        return points
    }

    // MARK: - Mix table

    private func readMixTableChange(measureIndex: Int) throws {
        if majorVersion >= 5 {
            _ = try readI8()  // instrument
            try readRSEInstrument()
            if isExactly50 { try skip(1) }
            let volume = try readI8()
            let balance = try readI8()
            let chorus = try readI8()
            let reverb = try readI8()
            let phaser = try readI8()
            let tremolo = try readI8()
            _ = try readIntByteSizeString()  // tempo name
            let tempo = try readI32()
            if tempo > 0 { tempoChanges.append((measureIndex, tempo)) }
            for changed in [volume, balance, chorus, reverb, phaser, tremolo] where changed >= 0 {
                _ = try readI8()  // duration
            }
            if tempo >= 0 {
                _ = try readI8()  // tempo duration
                if isAfter50 { _ = try readBool() }  // hide tempo
            }
            _ = try readU8()  // flags
            _ = try readI8()  // wah
            if isAfter50 {
                _ = try readIntByteSizeString()  // effect name
                _ = try readIntByteSizeString()  // effect category
            }
        } else {
            _ = try readI8()  // instrument
            let volume = try readI8()
            let balance = try readI8()
            let chorus = try readI8()
            let reverb = try readI8()
            let phaser = try readI8()
            let tremolo = try readI8()
            let tempo = try readI32()
            if tempo > 0 { tempoChanges.append((measureIndex, tempo)) }
            for changed in [volume, balance, chorus, reverb, phaser, tremolo] where changed >= 0 {
                _ = try readI8()
            }
            if tempo >= 0 { _ = try readI8() }
            if majorVersion >= 4 { _ = try readU8() }  // flags
        }
    }

    private func applyTempoChanges() {
        guard !tempoChanges.isEmpty else { return }
        for index in headers.indices {
            var bpm = initialTempo
            for change in tempoChanges where change.measureIndex <= index {
                bpm = change.bpm
            }
            headers[index].tempo = Tempo(value: bpm)
        }
    }

    // MARK: - Notes

    private func readNotes(beat: inout Beat, voiceIndex: Int, noteEffect: NoteEffects,
                           measureIndex: Int, trackIndex: Int, beats: [Int: Beat]) throws {
        let stringFlags = try readU8()
        let track = tracks[trackIndex]
        let stringLimit = min(7, max(1, track.stringCount))
        for stringNumber in 1...stringLimit {
            guard stringFlags & (1 << (7 - stringNumber)) != 0 else { continue }
            var note = Note()
            note.string = stringNumber
            note.effects = noteEffect
            try readNote(note: &note, measureIndex: measureIndex, trackIndex: trackIndex,
                         voiceIndex: voiceIndex, beats: beats, currentBeat: beat)
            beat.voices[voiceIndex].notes.append(note)
        }
    }

    private func readNote(note: inout Note, measureIndex: Int, trackIndex: Int,
                          voiceIndex: Int, beats: [Int: Beat], currentBeat: Beat) throws {
        let flags = try readU8()
        note.effects.isGhost = flags & 0x04 != 0
        note.effects.isAccentuated = flags & 0x40 != 0
        if majorVersion >= 5 {
            note.effects.isHeavyAccentuated = flags & 0x02 != 0
        }

        var noteType = 1
        if flags & 0x20 != 0 {
            noteType = try readU8()
        }

        if majorVersion >= 5 {
            if flags & 0x10 != 0 {
                let dynamic = try readI8()
                note.velocity = unpackVelocity(dynamic)
            }
            if flags & 0x20 != 0 {
                let fret = try readI8()
                note.fret = noteType == 2 ? tiedNoteValue(
                    trackIndex: trackIndex, measureIndex: measureIndex,
                    voiceIndex: voiceIndex, stringNumber: note.string,
                    beats: beats, currentBeat: currentBeat
                ) : fret
            }
            if flags & 0x80 != 0 {
                _ = try readI8()
                _ = try readI8()
            }
            if flags & 0x01 != 0 { _ = try readF64() }
            _ = try readU8()  // swap accidentals
        } else {
            if flags & 0x01 != 0 {
                _ = try readI8()  // duration
                _ = try readI8()  // tuplet
            }
            if flags & 0x10 != 0 {
                let dynamic = try readI8()
                note.velocity = unpackVelocity(dynamic)
            }
            if flags & 0x20 != 0 {
                let fret = try readI8()
                note.fret = noteType == 2 ? tiedNoteValue(
                    trackIndex: trackIndex, measureIndex: measureIndex,
                    voiceIndex: voiceIndex, stringNumber: note.string,
                    beats: beats, currentBeat: currentBeat
                ) : fret
            }
            if flags & 0x80 != 0 {
                _ = try readI8()
                _ = try readI8()
            }
        }

        note.fret = clamp(note.fret, 0, 99)

        if flags & 0x08 != 0 {
            try readNoteEffects(note: &note)
        }

        switch noteType {
        case 2: note.isTiedNote = true
        case 3: note.effects.isDead = true
        default: break
        }
    }

    private func unpackVelocity(_ dynamic: Int) -> Int {
        clamp(15 + 16 * dynamic - 16, 1, 127)
    }

    private func tiedNoteValue(trackIndex: Int, measureIndex: Int, voiceIndex: Int,
                               stringNumber: Int, beats: [Int: Beat], currentBeat: Beat) -> Int {
        func find(in beat: Beat) -> Int? {
            guard voiceIndex < beat.voices.count else { return nil }
            for note in beat.voices[voiceIndex].notes.reversed()
            where note.string == stringNumber && !note.isTiedNote {
                return note.fret
            }
            return nil
        }
        if let value = find(in: currentBeat) { return value }
        for beat in beats.values.sorted(by: { $0.start > $1.start }) {
            if let value = find(in: beat) { return value }
        }
        let track = tracks[trackIndex]
        for measure in track.measures.reversed() {
            for beat in measure.beats.reversed() {
                if let value = find(in: beat) { return value }
            }
        }
        return 0
    }

    private func readNoteEffects(note: inout Note) throws {
        if majorVersion >= 4 {
            let flags1 = try readI8()
            let flags2 = try readI8()
            note.effects.isHammer = flags1 & 0x02 != 0
            note.effects.isLetRing = flags1 & 0x08 != 0
            note.effects.isStaccato = flags2 & 0x01 != 0
            note.effects.isPalmMute = flags2 & 0x02 != 0
            note.effects.vibrato = note.effects.vibrato || flags2 & 0x40 != 0
            if flags1 & 0x01 != 0 { note.effects.bendPoints = try readBend() }
            if flags1 & 0x10 != 0 { note.effects.grace = try readGrace() }
            if flags2 & 0x04 != 0 { note.effects.tremoloPicking = try readTremoloPicking() }
            if flags2 & 0x08 != 0 { note.effects.isSlide = try readSlides() }
            if flags2 & 0x10 != 0 { note.effects.harmonic = try readHarmonic() }
            if flags2 & 0x20 != 0 { note.effects.trill = try readTrill() }
        } else {
            let flags = try readU8()
            note.effects.isHammer = flags & 0x02 != 0
            note.effects.isLetRing = flags & 0x08 != 0
            if flags & 0x01 != 0 { note.effects.bendPoints = try readBend() }
            if flags & 0x10 != 0 { note.effects.grace = try readGrace() }
            if flags & 0x04 != 0 { note.effects.isSlide = try readSlides() }
        }
    }

    private func readGrace() throws -> GraceNote {
        var grace = GraceNote()
        if majorVersion >= 5 {
            grace.fret = try readU8()
            _ = try readU8()   // dynamic
            grace.transition = GraceTransition(rawValue: String(try readU8())) ?? .none
            let rawDuration = try readU8()
            grace.duration = 1 << max(0, 7 - rawDuration)
            let flags = try readU8()
            grace.isDead = flags & 0x01 != 0
            grace.isOnBeat = flags & 0x02 != 0
        } else {
            grace.fret = try readI8()
            _ = try readU8()   // dynamic
            let rawDuration = try readU8()
            grace.duration = 1 << max(0, 7 - rawDuration)
            let transition = try readI8()
            grace.transition = transition == 1 ? .slide : (transition == 2 ? .bend : (transition == 3 ? .hammer : .none))
            grace.isDead = grace.fret == -1
        }
        return grace
    }

    private func readSlides() throws -> Bool {
        if majorVersion >= 5 {
            _ = try readU8()  // slide type bitmask
        } else if majorVersion == 4 {
            _ = try readI8()  // slide type
        }
        return true
    }

    private func readHarmonic() throws -> Harmonic {
        if majorVersion >= 5 {
            let type = try readI8()
            switch type {
            case 1: return Harmonic(type: .natural)
            case 2:
                _ = try readU8()  // semitone
                _ = try readI8()  // accidental
                _ = try readU8()  // octave
                return Harmonic(type: .artificial)
            case 3:
                let fret = try readU8()
                return Harmonic(type: .tap, data: fret)
            case 4: return Harmonic(type: .pinch)
            case 5: return Harmonic(type: .semi)
            default: return Harmonic(type: .natural)
            }
        } else {
            let type = try readI8()
            switch type {
            case 1: return Harmonic(type: .natural)
            case 3: return Harmonic(type: .tap)
            case 4: return Harmonic(type: .pinch)
            case 5: return Harmonic(type: .semi)
            default: return Harmonic(type: .artificial)
            }
        }
    }

    private func readTremoloPicking() throws -> TremoloPicking {
        let value = try readI8()
        return TremoloPicking(duration: value == 1 ? 8 : (value == 2 ? 16 : 32))
    }

    private func readTrill() throws -> Trill {
        let fret = try readI8()
        let period = try readI8()
        return Trill(fret: fret, duration: period == 1 ? 16 : (period == 2 ? 32 : 64))
    }
}
