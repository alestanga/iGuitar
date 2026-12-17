import Foundation

/// Tempo map of a song: where each measure starts and how long it lasts.
/// All positions are in playback ticks (PPQ 960).
struct SongTimeline {
    struct Segment {
        var measureIndex: Int      // 0-based
        var startTick: Int
        var lengthTicks: Int
        var startSeconds: Double
        var secondsPerTick: Double
    }

    private(set) var segments: [Segment] = []
    private(set) var totalTicks: Int = 0
    private(set) var totalSeconds: Double = 0

    init(song: Song) {
        var tick = 0
        var seconds = 0.0
        for (index, header) in song.measureHeaders.enumerated() {
            let length = max(1, Int((header.lengthFraction * Double(Timing.ticksPerWhole)).rounded()))
            let bpm = max(1, header.tempo.quarterBPM)
            let secondsPerTick = 60.0 / (Double(bpm) * Double(Timing.ticksPerQuarter))
            segments.append(Segment(
                measureIndex: index,
                startTick: tick,
                lengthTicks: length,
                startSeconds: seconds,
                secondsPerTick: secondsPerTick
            ))
            tick += length
            seconds += Double(length) * secondsPerTick
        }
        totalTicks = tick
        totalSeconds = seconds
    }

    func time(atTick targetTick: Int) -> Double {
        guard let segment = segments.last(where: { $0.startTick <= targetTick }) ?? segments.first else {
            return 0
        }
        let delta = max(0, targetTick - segment.startTick)
        return segment.startSeconds + Double(delta) * segment.secondsPerTick
    }

    func tick(atTime time: Double) -> Int {
        guard let segment = segments.last(where: { $0.startSeconds <= time }) ?? segments.first else {
            return 0
        }
        let delta = time - segment.startSeconds
        let tick = segment.startTick + Int((delta / segment.secondsPerTick).rounded())
        return min(max(0, tick), totalTicks)
    }

    /// Index of the measure containing a tick.
    func measureIndex(atTick tick: Int) -> Int? {
        segments.last(where: { $0.startTick <= tick && tick < $0.startTick + $0.lengthTicks })?.measureIndex
            ?? segments.last?.measureIndex
    }

    func secondsPerTick(atTick tick: Int) -> Double {
        segments.last(where: { $0.startTick <= tick })?.secondsPerTick
            ?? segments.first?.secondsPerTick
            ?? (60.0 / (120.0 * Double(Timing.ticksPerQuarter)))
    }
}

/// A single note to play back.
struct PlaybackEvent {
    var tick: Int
    var pitch: Int
    var velocity: Int
    var durationTicks: Int
    var trackIndex: Int
    var isPercussion: Bool
}

enum SongSequencer {
    /// Flattens a song into note events, sorted by time.
    static func events(for song: Song, trackIndices: Set<Int>? = nil) -> [PlaybackEvent] {
        var events: [PlaybackEvent] = []
        for (trackIndex, track) in song.tracks.enumerated() {
            if let allowed = trackIndices, !allowed.contains(trackIndex) { continue }
            if track.isMuted { continue }

            for measure in track.measures {
                for beat in measure.beats {
                    for voice in beat.voices {
                        for note in voice.notes {
                            if note.isTiedNote { continue }
                            let open = track.openStringPitch(note.string) ?? 0
                            let pitch = track.isPercussion
                                ? open + note.fret
                                : open + note.fret + track.offset
                            guard pitch > 0, pitch < 128 else { continue }
                            events.append(PlaybackEvent(
                                tick: measure.startTick + beat.start,
                                pitch: pitch,
                                velocity: note.velocity,
                                durationTicks: max(1, voice.duration.ticks),
                                trackIndex: trackIndex,
                                isPercussion: track.isPercussion
                            ))
                        }
                    }
                }
            }
        }
        return events.sorted { $0.tick < $1.tick }
    }
}
