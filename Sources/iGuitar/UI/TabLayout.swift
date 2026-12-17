#if canImport(CoreGraphics)
import CoreGraphics
#else
import Foundation
#endif

/// Visual metrics for tablature rendering. Values are in points at 100% zoom.
struct TabMetrics {
    var stringSpacing: CGFloat = 14
    var measurePadding: CGFloat = 10
    var minMeasureWidth: CGFloat = 92
    var quarterWidth: CGFloat = 36
    var minBeatWidth: CGFloat = 18
    var maxBeatWidth: CGFloat = 80
    var headerHeight: CGFloat = 32
    var annotationHeight: CGFloat = 16
    var systemBottomPadding: CGFloat = 16
    var leftMargin: CGFloat = 16
    var rightMargin: CGFloat = 16
    var gutterWidth: CGFloat = 36
}

struct TabNoteFrame: Identifiable {
    var noteID: UUID
    var string: Int
    var fret: Int
    var rect: CGRect
    var voiceIndex: Int

    var id: UUID { noteID }
}

struct TabBeatFrame: Identifiable {
    var id: UUID { beatID }
    var beatID: UUID
    var measureIndex: Int
    /// Absolute position of the beat, in playback ticks.
    var startTick: Int
    var rect: CGRect
    var notes: [TabNoteFrame]
}

struct TabMeasureFrame: Identifiable {
    var id: Int { measureIndex }
    var measureIndex: Int
    var startTick: Int
    var lengthTicks: Int
    var rect: CGRect
    var headerRect: CGRect
    var beats: [TabBeatFrame]
}

struct TabSystem {
    var rect: CGRect
    var stringTopY: CGFloat
    var measureFrames: [TabMeasureFrame]
}

struct TabLayoutResult {
    var systems: [TabSystem] = []
    var size: CGSize = .zero
    var stringCount: Int = 6
    var metrics = TabMetrics()

    static let empty = TabLayoutResult()

    var allMeasures: [TabMeasureFrame] { systems.flatMap(\.measureFrames) }

    func beatFrame(at point: CGPoint) -> TabBeatFrame? {
        for system in systems where system.rect.contains(point) {
            for measure in system.measureFrames where measure.rect.contains(point) {
                for beat in measure.beats where beat.rect.contains(point) {
                    return beat
                }
                return measure.beats.first
            }
        }
        return nil
    }

    func beatFrame(id: UUID) -> TabBeatFrame? {
        for system in systems {
            for measure in system.measureFrames {
                if let beat = measure.beats.first(where: { $0.beatID == id }) { return beat }
            }
        }
        return nil
    }

    func measureFrame(containingTick tick: Int) -> TabMeasureFrame? {
        allMeasures.last { $0.startTick <= tick }
    }

    func beatFrame(atTick tick: Int) -> TabBeatFrame? {
        guard let measure = measureFrame(containingTick: tick) else { return nil }
        return measure.beats.last { $0.startTick <= tick } ?? measure.beats.first
    }
}

enum TabLayout {
    static func build(track: Track, headers: [MeasureHeader], metrics: TabMetrics = TabMetrics(),
                      width: CGFloat) -> TabLayoutResult {
        guard !headers.isEmpty, !track.measures.isEmpty, width > 0 else {
            return TabLayoutResult(metrics: metrics)
        }
        let stringCount = max(1, track.stringCount)
        let stringsHeight = CGFloat(stringCount - 1) * metrics.stringSpacing
        let systemHeight = metrics.headerHeight + metrics.annotationHeight
            + stringsHeight + metrics.systemBottomPadding
        let contentLeft = metrics.leftMargin + metrics.gutterWidth
        let availableWidth = max(120, width - metrics.rightMargin - contentLeft)

        var result = TabLayoutResult(metrics: metrics)
        result.stringCount = stringCount

        var systems: [TabSystem] = []
        var pendingMeasures: [TabMeasureFrame] = []
        var systemTop: CGFloat = 0
        var usedWidth: CGFloat = 0

        func flushSystem() {
            guard !pendingMeasures.isEmpty else { return }
            let rect = CGRect(x: 0, y: systemTop,
                              width: max(width, contentLeft + usedWidth),
                              height: systemHeight)
            systems.append(TabSystem(
                rect: rect,
                stringTopY: systemTop + metrics.headerHeight + metrics.annotationHeight,
                measureFrames: pendingMeasures
            ))
            pendingMeasures = []
            usedWidth = 0
            systemTop += systemHeight
        }

        for (index, header) in headers.enumerated() {
            guard index < track.measures.count else { break }
            let measure = track.measures[index]
            let measureWidth = measureWidth(for: measure, header: header, metrics: metrics)
            if !pendingMeasures.isEmpty && usedWidth + measureWidth > availableWidth {
                flushSystem()
            }
            let originX = contentLeft + usedWidth
            let stringTop = systemTop + metrics.headerHeight + metrics.annotationHeight
            let frame = makeMeasureFrame(
                measure: measure, header: header, index: index,
                x: originX, width: measureWidth, systemTop: systemTop,
                stringTop: stringTop, stringCount: stringCount, metrics: metrics
            )
            pendingMeasures.append(frame)
            usedWidth += measureWidth
            if header.lineBreak {
                flushSystem()
            }
        }
        flushSystem()

        result.systems = systems
        result.size = CGSize(width: width, height: max(systemTop, systemHeight))
        return result
    }

    private static func measureWidth(for measure: Measure, header: MeasureHeader,
                                     metrics: TabMetrics) -> CGFloat {
        let timeWidth = CGFloat(header.lengthFraction) * 4 * metrics.quarterWidth
        var width = max(metrics.minMeasureWidth, timeWidth)
        let content = max(1, width - 2 * metrics.measurePadding)
        let measureLength = max(1, Int((header.lengthFraction * Double(Timing.ticksPerWhole)).rounded()))

        // Make room for long annotations (chord names, text).
        for beat in measure.beats {
            let fraction = CGFloat(beat.start) / CGFloat(measureLength)
            let x = metrics.measurePadding + fraction * content
            let label = [beat.chord?.name, beat.text].compactMap { $0 }.joined(separator: " ")
            if !label.isEmpty {
                let needed = x + CGFloat(label.count) * 6.0 + 12
                width = max(width, needed + metrics.measurePadding)
            }
        }
        return width
    }

    private static func makeMeasureFrame(measure: Measure, header: MeasureHeader, index: Int,
                                         x: CGFloat, width: CGFloat, systemTop: CGFloat,
                                         stringTop: CGFloat, stringCount: Int,
                                         metrics: TabMetrics) -> TabMeasureFrame {
        let lengthTicks = max(1, Int((header.lengthFraction * Double(Timing.ticksPerWhole)).rounded()))
        let content = max(1, width - 2 * metrics.measurePadding)
        let stringsHeight = CGFloat(stringCount - 1) * metrics.stringSpacing

        let sortedBeats = measure.beats.sorted { $0.start < $1.start }
        var beatFrames: [TabBeatFrame] = []

        for (beatIndex, beat) in sortedBeats.enumerated() {
            let fraction = CGFloat(max(0, beat.start)) / CGFloat(lengthTicks)
            let beatX = x + metrics.measurePadding + fraction * content
            let nextX: CGFloat
            if beatIndex + 1 < sortedBeats.count {
                let nextFraction = CGFloat(max(0, sortedBeats[beatIndex + 1].start)) / CGFloat(lengthTicks)
                nextX = x + metrics.measurePadding + nextFraction * content
            } else {
                nextX = x + width - metrics.measurePadding
            }
            let rectWidth = max(metrics.minBeatWidth, min(metrics.maxBeatWidth, nextX - beatX))
            let beatRect = CGRect(x: beatX, y: stringTop - 12,
                                  width: rectWidth, height: stringsHeight + 24)

            var noteFrames: [TabNoteFrame] = []
            for (voiceIndex, voice) in beat.voices.enumerated() {
                for note in voice.notes {
                    let string = min(max(1, note.string), stringCount)
                    let y = stringTop + CGFloat(string - 1) * metrics.stringSpacing
                    let xOffset = CGFloat(voiceIndex) * 2
                    let noteRect = CGRect(x: beatX + xOffset, y: y - 9, width: 30, height: 18)
                    noteFrames.append(TabNoteFrame(noteID: note.id, string: string,
                                                   fret: note.fret, rect: noteRect,
                                                   voiceIndex: voiceIndex))
                }
            }

            beatFrames.append(TabBeatFrame(
                beatID: beat.id,
                measureIndex: index,
                startTick: measure.startTick + beat.start,
                rect: beatRect,
                notes: noteFrames
            ))
        }

        return TabMeasureFrame(
            measureIndex: index,
            startTick: measure.startTick,
            lengthTicks: lengthTicks,
            rect: CGRect(x: x, y: systemTop, width: width,
                         height: metrics.headerHeight + metrics.annotationHeight
                            + stringsHeight + metrics.systemBottomPadding),
            headerRect: CGRect(x: x, y: systemTop, width: width, height: metrics.headerHeight),
            beats: beatFrames
        )
    }
}
