import Foundation

/// Reads Guitar Pro 6 `.gpx` files: a GPIF XML document (`score.gpif`) inside a
/// BCFZ/BCFS container.
enum GPXReader {
    enum ReadError: LocalizedError {
        case missingScore
        case invalidRoot(String)
        case noTracks

        var errorDescription: String? {
            switch self {
            case .missingScore: return "The .gpx container does not contain score.gpif."
            case .invalidRoot(let name): return "Unexpected GPIF root element: \(name)."
            case .noTracks: return "The song contains no tracks."
            }
        }
    }

    static func read(data: Data) throws -> Song {
        let container = try GPXContainer(data: data)
        guard let scoreData = container.file(named: "score.gpif") else {
            throw ReadError.missingScore
        }
        let root = try XMLTreeParser.parse(scoreData)
        guard root.name == "GPIF" else {
            throw ReadError.invalidRoot(root.name)
        }

        var song = Song()
        song.sourceFormat = .guitarProX
        readScoreInfo(root, into: &song)

        let trackNodes = root.child("Tracks")?.children(named: "Track") ?? []
        guard !trackNodes.isEmpty else { throw ReadError.noTracks }
        let trackByID = Dictionary(uniqueKeysWithValues: trackNodes.compactMap { node -> (String, XMLNode)? in
            guard let id = node.attribute("id") else { return nil }
            return (id, node)
        })

        let masterTrack = root.child("MasterTrack")
        let orderIDs = (masterTrack?.child("Tracks")?.trimmedText ?? "")
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        let orderedTracks: [XMLNode] = orderIDs.compactMap { trackByID[$0] }
        let finalTracks = orderedTracks.isEmpty ? trackNodes : orderedTracks

        let masterBarNodes = root.child("MasterBars")?.children(named: "MasterBar") ?? []
        guard !masterBarNodes.isEmpty else { throw ReadError.noTracks }

        let headers = makeMeasureHeaders(masterBarNodes: masterBarNodes, masterTrack: masterTrack)
        song.measureHeaders = headers

        // Indexes for the id-reference graph.
        let bars = indexByID(root.child("Bars")?.children(named: "Bar") ?? [])
        let voices = indexByID(root.child("Voices")?.children(named: "Voice") ?? [])
        let beats = indexByID(root.child("Beats")?.children(named: "Beat") ?? [])
        let notes = indexByID(root.child("Notes")?.children(named: "Note") ?? [])
        let rhythms = indexByID(root.child("Rhythms")?.children(named: "Rhythm") ?? [])

        // Tied-note destinations: notes referenced by a Tie are continuations.
        var tiedDestinations = Set<String>()
        for note in notes.values {
            if let destination = note.child("Tie")?.attribute("destination") {
                tiedDestinations.insert(destination)
            }
        }

        // Staff offsets: grand-staff tracks consume two bar ids per master bar.
        var staffOffsets: [Int] = []
        var staffCursor = 0
        for trackNode in finalTracks {
            staffOffsets.append(staffCursor)
            let instrumentName = trackNode.child("Instrument")?.trimmedText ?? ""
            let isGrandStaff = instrumentName.lowercased().hasSuffix("-gs")
                || instrumentName.localizedCaseInsensitiveContains("grandstaff")
            staffCursor += isGrandStaff ? 2 : 1
        }

        var measureStart = 0
        var measureStarts: [Int] = []
        for header in headers {
            measureStarts.append(measureStart)
            measureStart += Int((header.lengthFraction * Double(Timing.ticksPerWhole)).rounded())
        }

        for (trackIndex, trackNode) in finalTracks.enumerated() {
            var track = makeTrack(trackNode, index: trackIndex)

            for (measureIndex, masterBar) in masterBarNodes.enumerated() {
                let barIDs = (masterBar.child("Bars")?.trimmedText ?? "")
                    .split(whereSeparator: { $0.isWhitespace })
                    .map(String.init)
                let staffIndex = staffOffsets[trackIndex]
                let barID = staffIndex < barIDs.count ? barIDs[staffIndex] : "-1"

                var measure = Measure(number: measureIndex + 1)
                measure.startTick = measureStarts[measureIndex]
                measure.keySignature = headers[measureIndex].keySignature
                if let barNode = bars[barID] {
                    measure.clef = clef(from: barNode.child("Clef")?.trimmedText)
                    measure.beats = makeBeats(
                        bar: barNode, voices: voices, beats: beats, notes: notes,
                        rhythms: rhythms, tiedDestinations: tiedDestinations,
                        isPercussion: track.isPercussion
                    )
                }
                track.measures.append(measure)
            }

            song.channels.append(makeChannel(for: trackNode, index: trackIndex,
                                             isPercussion: track.isPercussion))
            track.channelId = trackIndex + 1
            song.tracks.append(track)
        }
        return song
    }

    // MARK: - Metadata

    private static func readScoreInfo(_ root: XMLNode, into song: inout Song) {
        guard let score = root.child("Score") else { return }
        song.name = score.child("Title")?.trimmedText ?? ""
        song.artist = score.child("Artist")?.trimmedText ?? ""
        song.album = score.child("Album")?.trimmedText ?? ""
        song.writer = score.child("Words")?.trimmedText ?? ""
        song.author = score.child("Music")?.trimmedText ?? song.writer
        song.copyright = score.child("Copyright")?.trimmedText ?? ""
        song.transcriber = score.child("Tabber")?.trimmedText ?? ""
        let instructions = score.child("Instructions")?.trimmedText ?? ""
        let notices = score.child("Notices")?.trimmedText ?? ""
        song.comments = [instructions, notices].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    // MARK: - Headers

    private static func makeMeasureHeaders(masterBarNodes: [XMLNode],
                                           masterTrack: XMLNode?) -> [MeasureHeader] {
        var tempoByBar: [Int: Int] = [:]
        for automation in masterTrack?.child("Automations")?.children(named: "Automation") ?? [] {
            guard automation.child("Type")?.trimmedText == "Tempo" else { continue }
            let bar = Int(automation.child("Bar")?.trimmedText ?? "0") ?? 0
            let bpm = parseTempo(automation.child("Value")?.trimmedText ?? "")
            tempoByBar[bar] = bpm
        }

        var headers: [MeasureHeader] = []
        var runningTempo = tempoByBar[0] ?? 120
        var keyAccidentals = 0

        for (index, node) in masterBarNodes.enumerated() {
            if let bpm = tempoByBar[index] { runningTempo = bpm }

            var header = MeasureHeader(id: index + 1)
            header.tempo = Tempo(value: runningTempo)

            if let time = node.child("Time")?.trimmedText {
                let parts = time.split(separator: "/")
                if parts.count == 2 {
                    header.timeSignature = TimeSignature(
                        numerator: Int(parts[0]) ?? 4,
                        denominator: Int(parts[1]) ?? 4
                    )
                }
            }
            if let repeatNode = node.child("Repeat") {
                header.repeatOpen = repeatNode.attribute("start") == "true"
                if repeatNode.attribute("end") == "true" {
                    header.repeatClose = Int(repeatNode.attribute("count") ?? "2") ?? 2
                }
            }
            if let endings = node.child("AlternateEndings")?.trimmedText, !endings.isEmpty {
                header.repeatAlternatives = endings
                    .split(whereSeparator: { $0.isWhitespace })
                    .compactMap { Int($0) }
            }
            if let section = node.child("Section") {
                let text = section.child("Text")?.trimmedText ?? ""
                let letter = section.child("Letter")?.trimmedText ?? ""
                let name = text.isEmpty ? letter : text
                if !name.isEmpty {
                    header.marker = Marker(name: name)
                }
            }
            if let feel = node.child("TripletFeel")?.trimmedText {
                if feel.hasPrefix("Triplet16") || feel.hasPrefix("Scottish16") || feel.hasPrefix("Dotted16") {
                    header.tripletFeel = .sixteenth
                } else if feel.hasPrefix("Triplet8") || feel.hasPrefix("Scottish8") || feel.hasPrefix("Dotted8") {
                    header.tripletFeel = .eighth
                } else {
                    header.tripletFeel = .none
                }
            }
            if let accidentalText = node.child("Key")?.child("AccidentalCount")?.trimmedText,
               let count = Int(accidentalText) {
                keyAccidentals = count >= 0 ? min(14, count) : min(14, 7 + (-count))
            }
            header.keySignature = KeySignature(accidentals: keyAccidentals)
            headers.append(header)
        }
        return headers
    }

    private static func parseTempo(_ value: String) -> Int {
        let parts = value.split(whereSeparator: { $0.isWhitespace })
        let base = Int(parts.first ?? "120") ?? 120
        let reference = parts.count > 1 ? Int(parts[1]) ?? 2 : 2
        let multipliers: [Int: Double] = [1: 0.5, 2: 1.0, 3: 1.5, 4: 2.0, 5: 3.0]
        return max(1, Int((Double(base) * (multipliers[reference] ?? 1.0)).rounded()))
    }

    // MARK: - Tracks

    private static func makeTrack(_ node: XMLNode, index: Int) -> Track {
        var track = Track()
        track.name = node.child("Name")?.trimmedText ?? "Track \(index + 1)"

        if let colorText = node.child("Color")?.trimmedText {
            let parts = colorText.split(whereSeparator: { $0.isWhitespace }).compactMap { Int($0) }
            if parts.count >= 3 {
                track.color = TrackColor(red: parts[0], green: parts[1], blue: parts[2])
            }
        }

        // Tuning can live on the track or on a staff; the first one wins.
        var tuningPitches: [Int]? = nil
        var capo = 0
        for property in allProperties(in: node) {
            switch property.attribute("name") {
            case "Tuning":
                if tuningPitches == nil,
                   let pitches = property.child("Pitches")?.trimmedText {
                    tuningPitches = pitches.split(whereSeparator: { $0.isWhitespace }).compactMap { Int($0) }
                }
            case "CapoFret":
                capo = Int(property.child("Fret")?.trimmedText ?? "0") ?? 0
            default:
                break
            }
        }
        // GPIF tuning is lowest string first; the app model is highest first.
        track.tuning = Array((tuningPitches ?? []).reversed())
        track.offset = capo

        track.isPercussion = isPercussion(node)
        if track.isPercussion {
            // Drum tracks get a neutral multi-line staff.
            track.tuning = Array(repeating: 0, count: 6)
        } else if track.tuning.isEmpty {
            track.tuning = [64, 59, 55, 50, 45, 40]
        }
        return track
    }

    private static func isPercussion(_ node: XMLNode) -> Bool {
        if node.firstDescendant(named: "GeneralMidi")?.attribute("table") == "Percussion" {
            return true
        }
        if let type = node.firstDescendant(named: "InstrumentSet")?.child("Type")?.trimmedText,
           type == "drumKit" {
            return true
        }
        return false
    }

    private static func makeChannel(for node: XMLNode, index: Int,
                                    isPercussion: Bool) -> Channel {
        var channel = Channel(id: index + 1)
        channel.bank = isPercussion ? 128 : 0
        channel.name = node.child("Name")?.trimmedText ?? "Track \(index + 1)"

        if let programText = node.firstDescendant(named: "GeneralMidi")?.child("Program")?.trimmedText,
           let program = Int(programText) {
            channel.program = program
        } else if let programText = node.firstDescendant(named: "MIDI")?.child("Program")?.trimmedText,
                  let program = Int(programText) {
            channel.program = program
        }
        return channel
    }

    private static func allProperties(in node: XMLNode) -> [XMLNode] {
        var result: [XMLNode] = []
        func walk(_ current: XMLNode) {
            if current.name == "Property" { result.append(current) }
            for child in current.children { walk(child) }
        }
        walk(node)
        return result
    }

    // MARK: - Measures and beats

    private static func makeBeats(bar: XMLNode, voices: [String: XMLNode],
                                  beats: [String: XMLNode], notes: [String: XMLNode],
                                  rhythms: [String: XMLNode],
                                  tiedDestinations: Set<String>,
                                  isPercussion: Bool) -> [Beat] {
        let voiceIDs = (bar.child("Voices")?.trimmedText ?? "")
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)

        var beatSlots: [Int: Beat] = [:]

        for (voiceIndex, voiceID) in voiceIDs.enumerated() {
            guard voiceIndex < 2, voiceID != "-1", let voiceNode = voices[voiceID] else { continue }
            let beatIDs = (voiceNode.child("Beats")?.trimmedText ?? "")
                .split(whereSeparator: { $0.isWhitespace })
                .map(String.init)

            var position = 0
            for beatID in beatIDs {
                guard beatID != "-1", let beatNode = beats[beatID] else { continue }
                guard let rhythmID = beatNode.child("Rhythm")?.attribute("ref"),
                      let rhythmNode = rhythms[rhythmID] else { continue }
                let duration = makeDuration(rhythmNode)

                var slot: Beat
                if let existing = beatSlots[position] {
                    slot = existing
                } else {
                    slot = makeEmptyBeat(at: position)
                }
                slot.voices[voiceIndex].duration = duration

                let noteIDs = (beatNode.child("Notes")?.trimmedText ?? "")
                    .split(whereSeparator: { $0.isWhitespace })
                    .map(String.init)
                for noteID in noteIDs {
                    guard noteID != "-1", let noteNode = notes[noteID] else { continue }
                    var note = makeNote(noteNode, isPercussion: isPercussion)
                    if tiedDestinations.contains(noteID) { note.isTiedNote = true }
                    slot.voices[voiceIndex].notes.append(note)
                }

                if let freeText = beatNode.child("FreeText")?.trimmedText, !freeText.isEmpty {
                    slot.text = freeText
                }
                applyBeatProperties(beatNode, to: &slot)

                beatSlots[position] = slot
                position += duration.ticks
            }
        }
        return beatSlots.values.sorted { $0.start < $1.start }
    }

    private static func makeEmptyBeat(at position: Int) -> Beat {
        var beat = Beat()
        beat.start = position
        var first = Voice(); first.isEmpty = true
        var second = Voice(); second.isEmpty = true
        beat.voices = [first, second]
        return beat
    }

    private static func makeDuration(_ rhythm: XMLNode) -> Duration {
        var duration = Duration(value: 4)
        switch rhythm.child("NoteValue")?.trimmedText ?? "Quarter" {
        case "Whole": duration.value = 1
        case "Half": duration.value = 2
        case "Quarter": duration.value = 4
        case "Eighth": duration.value = 8
        case "16th": duration.value = 16
        case "32nd": duration.value = 32
        case "64th": duration.value = 64
        case "128th": duration.value = 128
        case "256th": duration.value = 256
        case "DoubleWhole", "Long": duration.value = 1
        default: duration.value = 4
        }
        duration.dots = rhythm.children(named: "AugmentationDot").count
        if let tuplet = rhythm.child("PrimaryTuplet") {
            duration.tuplet = Tuplet(
                enters: tuplet.intAttribute("num", default: 3),
                times: tuplet.intAttribute("den", default: 2)
            )
        }
        return duration
    }

    private static func makeNote(_ node: XMLNode, isPercussion: Bool) -> Note {
        var note = Note()
        note.string = 1
        for property in node.child("Properties")?.children(named: "Property") ?? [] {
            switch property.attribute("name") {
            case "String":
                let zeroBased = Int(property.child("String")?.trimmedText ?? "0") ?? 0
                note.string = zeroBased + 1
            case "Fret":
                note.fret = Int(property.child("Fret")?.trimmedText ?? "0") ?? 0
            case "Midi":
                let midi = Int(property.child("Number")?.trimmedText ?? "0") ?? 0
                if isPercussion && midi > 0 { note.fret = midi }
            case "Muted":
                note.effects.isDead = property.child("Enable") != nil
            case "PalmMuted":
                note.effects.isPalmMute = property.child("Enable") != nil
            case "HopoOrigin":
                note.effects.isHammer = property.child("Enable") != nil
            case "LeftHandTapped":
                note.effects.isTapping = property.child("Enable") != nil
            case "Slide":
                note.effects.isSlide = true
            case "HarmonicType":
                if let type = property.child("HType")?.trimmedText, type != "noharmonic" {
                    note.effects.harmonic = Harmonic(type: harmonicType(from: type))
                }
            case "Bended":
                let origin = property.parentBendValues(node)
                if !origin.isEmpty { note.effects.bendPoints = origin }
            default:
                break
            }
        }
        if let velocityText = node.child("Velocity")?.trimmedText, let velocity = Int(velocityText) {
            note.velocity = min(127, max(1, velocity))
        }
        if node.child("LetRing") != nil { note.effects.isLetRing = true }
        if node.child("AntiAccent")?.trimmedText == "Normal" { note.effects.isGhost = true }
        if let vibrato = node.child("Vibrato")?.trimmedText, !vibrato.isEmpty {
            note.effects.vibrato = true
        }
        if let accentText = node.child("Accent")?.trimmedText, let accent = parseInt(accentText) {
            note.effects.isStaccato = accent & 0x01 != 0
            note.effects.isHeavyAccentuated = accent & 0x04 != 0
            note.effects.isAccentuated = accent & 0x08 != 0
        }
        if let trillText = node.child("Trill")?.trimmedText, let fret = Int(trillText) {
            note.effects.trill = Trill(fret: fret, duration: 16)
        }
        return note
    }

    private static func harmonicType(from text: String) -> HarmonicType {
        switch text {
        case "artificial": return .artificial
        case "pinch": return .pinch
        case "tap": return .tap
        case "semi": return .semi
        default: return .natural
        }
    }

    private static func applyBeatProperties(_ node: XMLNode, to beat: inout Beat) {
        for property in node.child("Properties")?.children(named: "Property") ?? [] {
            switch property.attribute("name") {
            case "Brush":
                let direction = property.child("Direction")?.trimmedText ?? "Down"
                beat.stroke = Stroke(direction: direction.lowercased() == "up" ? .up : .down, value: 8)
            case "PickStroke":
                let direction = property.child("Direction")?.trimmedText ?? "Down"
                beat.pickStroke = direction.lowercased() == "up" ? .up : .down
            case "Slapped":
                if beat.voices.first?.notes.isEmpty == false {
                    beat.voices[0].notes[0].effects.isSlapping = true
                }
            case "Popped":
                if beat.voices.first?.notes.isEmpty == false {
                    beat.voices[0].notes[0].effects.isPopping = true
                }
            default:
                break
            }
        }
    }

    private static func clef(from text: String?) -> Clef {
        switch text {
        case "F4": return .bass
        case "C4": return .alto
        case "C3": return .tenor
        default: return .treble
        }
    }

    /// Parses integer text, accepting hexadecimal with an 0x prefix.
    private static func parseInt(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.lowercased().hasPrefix("0x") {
            return Int(trimmed.dropFirst(2), radix: 16)
        }
        return Int(trimmed)
    }

    private static func indexByID(_ nodes: [XMLNode]) -> [String: XMLNode] {
        var result: [String: XMLNode] = [:]
        for node in nodes {
            if let id = node.attribute("id") { result[id] = node }
        }
        return result
    }
}

private extension XMLNode {
    /// Collects bend curve values from the neighbouring bend properties.
    func parentBendValues(_ noteNode: XMLNode) -> [BendPoint] {
        var points: [BendPoint] = []
        let properties = noteNode.child("Properties")?.children(named: "Property") ?? []
        func value(_ name: String, _ childName: String) -> Int? {
            guard let property = properties.first(where: { $0.attribute("name") == name }) else { return nil }
            return Int(property.child(childName)?.trimmedText ?? "")
        }
        if let origin = value("BendOriginValue", "Float") {
            points.append(BendPoint(position: 0, value: origin))
        }
        if let destination = value("BendDestinationValue", "Float") {
            points.append(BendPoint(position: 12, value: destination))
        }
        return points
    }
}
