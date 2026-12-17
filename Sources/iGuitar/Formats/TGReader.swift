import Foundation

/// Reads TuxGuitar 2.x `.tg` files: a ZIP containing `version.txt` and `content.xml`.
enum TGReader {
    enum ReadError: LocalizedError {
        case missingContent
        case invalidRoot(String)
        case noTracks

        var errorDescription: String? {
            switch self {
            case .missingContent: return "The .tg archive does not contain content.xml."
            case .invalidRoot(let name): return "Unexpected XML root element: \(name)."
            case .noTracks: return "The song contains no tracks."
            }
        }
    }

    static func read(data: Data) throws -> Song {
        let archive = try ZipArchive(data: data)
        guard let content = archive.data(matching: "content.xml") else {
            throw ReadError.missingContent
        }
        return try read(contentXML: content)
    }

    /// Parses the `content.xml` payload of a `.tg` archive.
    static func read(contentXML: Data) throws -> Song {
        let root = try XMLTreeParser.parse(contentXML)
        guard root.name == "TuxGuitarFile" else {
            throw ReadError.invalidRoot(root.name)
        }
        guard let songNode = root.child("TGSong") else {
            throw ReadError.invalidRoot(root.name)
        }

        var song = Song()
        song.sourceFormat = .tuxGuitar
        song.name = text(songNode, "name")
        song.artist = text(songNode, "artist")
        song.album = text(songNode, "album")
        song.author = text(songNode, "author")
        song.date = text(songNode, "date")
        song.copyright = text(songNode, "copyright")
        song.writer = text(songNode, "writer")
        song.transcriber = text(songNode, "transcriber")
        song.comments = text(songNode, "comments")

        song.channels = songNode.children(named: "TGChannel").map(readChannel)
        song.measureHeaders = readMeasureHeaders(songNode.children(named: "TGMeasureHeader"))

        let trackNodes = songNode.children(named: "TGTrack")
        guard !trackNodes.isEmpty else { throw ReadError.noTracks }

        for trackNode in trackNodes {
            song.tracks.append(readTrack(trackNode, headers: song.measureHeaders,
                                         channels: song.channels))
        }
        return song
    }

    // MARK: - Channels

    private static func readChannel(_ node: XMLNode) -> Channel {
        var channel = Channel(id: int(node, "id"))
        channel.bank = int(node, "bank")
        channel.program = int(node, "program")
        channel.volume = int(node, "volume", default: 127)
        channel.balance = int(node, "balance", default: 64)
        channel.chorus = int(node, "chorus")
        channel.reverb = int(node, "reverb")
        channel.phaser = int(node, "phaser")
        channel.tremolo = int(node, "tremolo")
        channel.name = text(node, "name")
        for parameter in node.children(named: "TGChannelParameter") {
            if let key = parameter.attribute("key"), let value = parameter.attribute("value") {
                channel.parameters[key] = value
            }
        }
        return channel
    }

    // MARK: - Measure headers

    private static func readMeasureHeaders(_ nodes: [XMLNode]) -> [MeasureHeader] {
        var headers: [MeasureHeader] = []
        var timeSignature = TimeSignature()
        var tempo = Tempo()
        var tripletFeel: TripletFeel = .none

        for (index, node) in nodes.enumerated() {
            if let tsNode = node.child("timeSignature") {
                timeSignature = TimeSignature(
                    numerator: tsNode.intAttribute("numerator", default: 4),
                    denominator: tsNode.intAttribute("denominator", default: 4)
                )
            }
            if let tempoNode = node.child("tempo") {
                tempo = Tempo(
                    value: tempoNode.intText == 0 ? 120 : tempoNode.intText,
                    base: tempoNode.intAttribute("base", default: 4),
                    isDotted: tempoNode.attribute("dotted") == "true"
                )
            }
            if let feel = node.child("tripletFeel") {
                tripletFeel = TripletFeel(rawValue: feel.trimmedText) ?? .none
            }

            var header = MeasureHeader(id: index + 1)
            header.timeSignature = timeSignature
            header.tempo = tempo
            header.tripletFeel = tripletFeel
            header.repeatOpen = node.child("repeatOpen") != nil
            if let repeatClose = node.child("repeatClose") {
                header.repeatClose = repeatClose.intText
            }
            if let alternative = node.child("repeatAlternative") {
                header.repeatAlternatives = alternative.children(named: "alternative").map { $0.intText }
            }
            if let markerNode = node.child("marker") {
                header.marker = Marker(
                    name: markerNode.trimmedText,
                    red: markerNode.intAttribute("R"),
                    green: markerNode.intAttribute("G"),
                    blue: markerNode.intAttribute("B")
                )
            }
            header.lineBreak = node.child("lineBreak") != nil
            headers.append(header)
        }
        return headers
    }

    // MARK: - Tracks

    private static func readTrack(_ node: XMLNode, headers: [MeasureHeader],
                                  channels: [Channel]) -> Track {
        var track = Track()
        track.name = text(node, "name")
        track.channelId = int(node, "channelId", default: 1)
        track.offset = int(node, "offset")
        if let color = node.child("color") {
            track.color = TrackColor(
                red: color.intAttribute("R", default: 255),
                green: color.intAttribute("G", default: 0),
                blue: color.intAttribute("B", default: 0)
            )
        }
        track.tuning = node.children(named: "TGString").map { $0.intText }
        if let maxFret = node.attribute("maxFret"), let value = Int(maxFret) {
            track.maxFret = value
        }
        if let soloMute = node.child("soloMute")?.trimmedText {
            track.isSolo = soloMute == "solo"
            track.isMuted = soloMute == "mute"
        }
        if let lyricNode = node.child("TGLyric") {
            var lyric = Lyric(from: lyricNode.intAttribute("from", default: 1))
            lyric.lines = lyricNode.text
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            while lyric.lines.last?.isEmpty == true { lyric.lines.removeLast() }
            track.lyric = lyric
        }
        track.isPercussion = channels.first { $0.id == track.channelId }?.isPercussion ?? false

        var clef: Clef = .treble
        var keySignature = KeySignature()
        var measureStart = 0
        let measureNodes = node.children(named: "TGMeasure")

        for (index, header) in headers.enumerated() {
            let measureLength = Int((header.lengthFraction * Double(Timing.ticksPerWhole)).rounded())
            if index < measureNodes.count {
                let measureNode = measureNodes[index]
                if let clefNode = measureNode.child("clef") {
                    clef = Clef(rawValue: clefNode.trimmedText) ?? clef
                }
                if let keyNode = measureNode.child("keySignature") {
                    keySignature = KeySignature(accidentals: keyNode.intText)
                }
                var measure = Measure(number: header.id)
                measure.clef = clef
                measure.keySignature = keySignature
                measure.startTick = measureStart
                measure.beats = readBeats(measureNode.children(named: "TGBeat"),
                                          stringCount: track.tuning.count)
                track.measures.append(measure)
            }
            measureStart += measureLength
        }
        return track
    }

    // MARK: - Beats

    private static func readBeats(_ nodes: [XMLNode], stringCount: Int) -> [Beat] {
        guard let firstPosition = nodes.first
            .flatMap({ Int($0.child("preciseStart")?.trimmedText ?? "") }) else {
            return []
        }

        var beats: [Beat] = []
        for node in nodes {
            let position = Int(node.child("preciseStart")?.trimmedText ?? "") ?? firstPosition
            var beat = Beat()
            // TuxGuitar positions are 1-based in quarter notes; the first beat of
            // a measure is at position 1. Offsets from the first beat give the
            // real rhythmic placement.
            let offset = Double(position - firstPosition) * Timing.tuxGuitarToPlayback
            beat.start = max(0, Int(offset.rounded()))

            if let strokeNode = node.child("stroke") {
                beat.stroke = Stroke(
                    direction: Direction(rawValue: strokeNode.attribute("direction") ?? "down") ?? .down,
                    value: strokeNode.intAttribute("value", default: 1)
                )
            }
            if let pick = node.child("pickStroke") {
                beat.pickStroke = PickStroke(rawValue: pick.trimmedText)
            }
            if let chordNode = node.child("chord") {
                var chord = Chord()
                chord.name = text(chordNode, "name")
                chord.firstFret = int(chordNode, "firstFret", default: 1)
                chord.strings = chordNode.children(named: "string").map { $0.trimmedText }
                beat.chord = chord
            }
            if let textNode = node.child("text") {
                beat.text = textNode.trimmedText
            }

            for voiceNode in node.children(named: "voice") {
                beat.voices.append(readVoice(voiceNode, stringCount: stringCount))
            }
            beats.append(beat)
        }
        return beats
    }

    private static func readVoice(_ node: XMLNode, stringCount: Int) -> Voice {
        var voice = Voice()
        voice.direction = node.attribute("direction").flatMap(Direction.init(rawValue:))
        voice.isEmpty = node.attribute("empty") == "true"

        if let durationNode = node.child("duration") {
            var duration = Duration(value: durationNode.intAttribute("value", default: 4))
            switch durationNode.attribute("dotted") {
            case "dotted": duration.dots = 1
            case "doubleDotted": duration.dots = 2
            default: duration.dots = 0
            }
            if let division = durationNode.child("divisionType") {
                duration.tuplet = Tuplet(
                    enters: division.intAttribute("enters", default: 1),
                    times: division.intAttribute("times", default: 1)
                )
            }
            voice.duration = duration
        }

        var lastVelocity = 95
        for noteNode in node.children(named: "note") {
            var note = Note()
            note.fret = noteNode.intAttribute("value")
            note.string = min(max(1, noteNode.intAttribute("string", default: 1)),
                              max(1, stringCount))
            note.velocity = noteNode.attributes["velocity"].flatMap(Int.init) ?? lastVelocity
            lastVelocity = note.velocity
            note.isTiedNote = noteNode.boolAttribute("tiedNote")
            note.effects = readEffects(noteNode)
            voice.notes.append(note)
        }
        return voice
    }

    private static func readEffects(_ node: XMLNode) -> NoteEffects {
        var effects = NoteEffects()
        for child in node.children {
            switch child.name {
            case "vibrato": effects.vibrato = true
            case "deadNote": effects.isDead = true
            case "slide": effects.isSlide = true
            case "hammer": effects.isHammer = true
            case "ghostNote": effects.isGhost = true
            case "accentuatedNote": effects.isAccentuated = true
            case "heavyAccentuatedNote": effects.isHeavyAccentuated = true
            case "palmMute": effects.isPalmMute = true
            case "staccato": effects.isStaccato = true
            case "tapping": effects.isTapping = true
            case "slapping": effects.isSlapping = true
            case "popping": effects.isPopping = true
            case "fadeIn": effects.isFadeIn = true
            case "letRing": effects.isLetRing = true
            case "bend": effects.bendPoints = readPoints(child)
            case "tremoloBar": effects.tremoloBarPoints = readPoints(child)
            case "harmonic":
                effects.harmonic = Harmonic(
                    type: HarmonicType(rawValue: child.attribute("type") ?? "N.H") ?? .natural,
                    data: child.intAttribute("data")
                )
            case "grace":
                effects.grace = GraceNote(
                    fret: child.intAttribute("fret"),
                    duration: child.intAttribute("duration", default: 16),
                    dynamic: child.intAttribute("dynamic"),
                    transition: GraceTransition(rawValue: child.attribute("transition") ?? "none") ?? .none,
                    isOnBeat: child.boolAttribute("onBeat"),
                    isDead: child.boolAttribute("dead")
                )
            case "trill":
                effects.trill = Trill(
                    fret: child.intAttribute("fret"),
                    duration: child.intAttribute("duration", default: 8)
                )
            case "tremoloPicking":
                effects.tremoloPicking = TremoloPicking(
                    duration: child.intAttribute("duration", default: 8)
                )
            case "alternativeEnharmonic":
                effects.alternateEnharmonic = true
            default:
                break
            }
        }
        return effects
    }

    private static func readPoints(_ node: XMLNode) -> [BendPoint] {
        node.children(named: "point").map {
            BendPoint(position: $0.intAttribute("position"), value: $0.intAttribute("value"))
        }
    }

    // MARK: - Helpers

    private static func text(_ node: XMLNode, _ name: String) -> String {
        node.child(name)?.trimmedText ?? ""
    }

    private static func int(_ node: XMLNode, _ name: String, default defaultValue: Int = 0) -> Int {
        guard let child = node.child(name) else { return defaultValue }
        return Int(child.trimmedText) ?? defaultValue
    }
}
