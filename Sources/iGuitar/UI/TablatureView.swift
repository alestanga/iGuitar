import SwiftUI

/// Scrollable, zoomable tablature view. Works with touch, trackpad/mouse and a
/// hardware keyboard (zoom and navigation shortcuts are handled by the parent).
struct TablatureView: View {
    let track: Track
    let headers: [MeasureHeader]
    let selectedBeatID: UUID?
    let playheadTick: Int
    let isPlaying: Bool
    @Binding var zoom: CGFloat

    var onSelectBeat: (TabBeatFrame) -> Void
    var onPlayFromBeat: (TabBeatFrame) -> Void
    var onPlayFromMeasure: (TabMeasureFrame) -> Void

    @State private var layout = TabLayoutResult.empty
    @GestureState private var pinch: CGFloat = 1
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geo in
            ScrollView([.horizontal, .vertical]) {
                canvas
                    .frame(width: layout.size.width, height: layout.size.height)
                    .scaleEffect(pinch, anchor: .topLeading)
                    .contentShape(Rectangle())
                    .gesture(tapGesture)
                    .contextMenu { contextMenu }
            }
            .scrollIndicators(.visible)
            .simultaneousGesture(pinchGesture)
            .onChange(of: geo.size.width, initial: true) { _, newWidth in
                rebuild(width: newWidth)
            }
            .onChange(of: zoom) { _, _ in
                rebuild(width: geo.size.width)
            }
            .onChange(of: track.id) { _, _ in
                rebuild(width: geo.size.width)
            }
        }
    }

    func zoomIn() { zoom = min(3, zoom + 0.2) }
    func zoomOut() { zoom = max(0.6, zoom - 0.2) }
    func resetZoom() { zoom = 1 }

    // MARK: - Gestures

    private var tapGesture: some Gesture {
        SpatialTapGesture()
            .onEnded { value in
                if let beat = layout.beatFrame(at: value.location) {
                    onSelectBeat(beat)
                }
            }
    }

    private var pinchGesture: some Gesture {
        MagnifyGesture()
            .updating($pinch) { value, state, _ in
                state = value.magnification
            }
            .onEnded { value in
                zoom = min(3, max(0.6, zoom * value.magnification))
            }
    }

    @ViewBuilder
    private var contextMenu: some View {
        if let selected = selectedBeatID.flatMap({ layout.beatFrame(id: $0) }) {
            Button {
                onPlayFromBeat(selected)
            } label: {
                Label("Play from here", systemImage: "play.fill")
            }
            if let measure = layout.allMeasures.first(where: { $0.measureIndex == selected.measureIndex }) {
                Button {
                    onPlayFromMeasure(measure)
                } label: {
                    Label("Play from measure start", systemImage: "play.circle")
                }
            }
        }
        Button {
            zoomIn()
        } label: {
            Label("Zoom in", systemImage: "plus.magnifyingglass")
        }
        Button {
            zoomOut()
        } label: {
            Label("Zoom out", systemImage: "minus.magnifyingglass")
        }
        Button {
            resetZoom()
        } label: {
            Label("Reset zoom", systemImage: "1.magnifyingglass")
        }
    }

    // MARK: - Layout

    private func rebuild(width: CGFloat) {
        guard width > 0 else { return }
        let metrics = TabMetrics().scaled(by: zoom)
        layout = TabLayout.build(track: track, headers: headers, metrics: metrics, width: width)
    }

    // MARK: - Canvas

    private var canvas: some View {
        Canvas { context, _ in
            let theme = TabTheme(colorScheme: colorScheme, trackColor: track.swiftUIColor)
            draw(context: &context, theme: theme)
        }
        .background(TabTheme(colorScheme: colorScheme, trackColor: track.swiftUIColor).background)
    }

    private func draw(context: inout GraphicsContext, theme: TabTheme) {
        let metrics = layout.metrics
        let stringCount = max(1, layout.stringCount)
        let stringSpacing = metrics.stringSpacing
        let fretSize = max(8, stringSpacing * 0.85)

        // Playhead measure
        if let measure = layout.measureFrame(containingTick: playheadTick), isPlaying {
            context.fill(Path(measure.rect.insetBy(dx: 1, dy: 2)),
                         with: .color(theme.accent.opacity(0.10)))
        }

        for system in layout.systems {
            let stringTop = system.stringTopY
            let stringsHeight = CGFloat(stringCount - 1) * stringSpacing

            // Track name + tuning labels in the gutter
            context.draw(
                Text(track.name.isEmpty ? "Track" : track.name)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(theme.secondary),
                at: CGPoint(x: metrics.leftMargin + metrics.gutterWidth / 2,
                            y: system.rect.minY + metrics.headerHeight + 8),
                anchor: .center
            )

            for stringIndex in 1...stringCount {
                let y = stringTop + CGFloat(stringIndex - 1) * stringSpacing
                if !track.isPercussion, let pitch = track.openStringPitch(stringIndex) {
                    context.draw(
                        Text(NoteNames.pitchClass(for: pitch))
                            .font(.system(size: 8))
                            .foregroundStyle(theme.secondary),
                        at: CGPoint(x: metrics.leftMargin + metrics.gutterWidth - 8, y: y),
                        anchor: .center
                    )
                }

                var line = Path()
                line.move(to: CGPoint(x: metrics.leftMargin + metrics.gutterWidth, y: y))
                line.addLine(to: CGPoint(x: system.rect.maxX - metrics.rightMargin, y: y))
                context.stroke(line, with: .color(theme.line), lineWidth: 0.7)
            }
            _ = stringsHeight

            for measure in system.measureFrames {
                drawMeasure(measure, system: system, context: &context,
                            theme: theme, fretSize: fretSize)
            }
        }
    }

    private func drawMeasure(_ measure: TabMeasureFrame, system: TabSystem,
                             context: inout GraphicsContext, theme: TabTheme,
                             fretSize: CGFloat) {
        let metrics = layout.metrics
        let stringTop = system.stringTopY
        let stringCount = max(1, layout.stringCount)
        let stringsHeight = CGFloat(stringCount - 1) * metrics.stringSpacing
        let header = measure.measureIndex < headers.count ? headers[measure.measureIndex] : MeasureHeader(id: 1)
        let previous = measure.measureIndex > 0 && measure.measureIndex - 1 < headers.count
            ? headers[measure.measureIndex - 1] : nil

        // Barline
        var barline = Path()
        barline.move(to: CGPoint(x: measure.rect.maxX, y: stringTop - 4))
        barline.addLine(to: CGPoint(x: measure.rect.maxX, y: stringTop + stringsHeight + 4))
        context.stroke(barline, with: .color(theme.line), lineWidth: 1.0)

        // Measure number
        context.draw(
            Text("\(header.id)")
                .font(.system(size: 8))
                .foregroundStyle(theme.secondary),
            at: CGPoint(x: measure.rect.minX + 10, y: measure.headerRect.minY + 9),
            anchor: .center
        )

        // Tempo and time signature on change
        var headerX = measure.rect.minX + 22
        if measure.measureIndex == 0 || previous?.tempo.quarterBPM != header.tempo.quarterBPM {
            let text = "♩=\(header.tempo.quarterBPM)"
            context.draw(
                Text(text).font(.system(size: 9)).foregroundStyle(theme.secondary),
                at: CGPoint(x: headerX + CGFloat(text.count) * 2.5, y: measure.headerRect.minY + 9),
                anchor: .center
            )
            headerX += CGFloat(text.count) * 5.5 + 8
        }
        if measure.measureIndex == 0 || previous?.timeSignature != header.timeSignature {
            context.draw(
                Text("\(header.timeSignature.numerator)/\(header.timeSignature.denominator)")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(theme.secondary),
                at: CGPoint(x: headerX + 10, y: measure.headerRect.minY + 9),
                anchor: .center
            )
        }

        // Marker
        if let marker = header.marker {
            context.draw(
                Text(marker.name)
                    .font(.system(size: 8, weight: .medium))
                    .foregroundStyle(theme.accent),
                at: CGPoint(x: measure.rect.minX + 8 + CGFloat(min(marker.name.count, 16)) * 2.2,
                            y: measure.headerRect.minY + 24),
                anchor: .center
            )
        }

        // Repeat signs
        if header.repeatOpen {
            var thick = Path()
            thick.move(to: CGPoint(x: measure.rect.minX + 1, y: stringTop - 4))
            thick.addLine(to: CGPoint(x: measure.rect.minX + 1, y: stringTop + stringsHeight + 4))
            context.stroke(thick, with: .color(theme.line), lineWidth: 2.2)
            drawRepeatDots(context: &context, theme: theme, x: measure.rect.minX + 7,
                           stringTop: stringTop, stringsHeight: stringsHeight, stringSpacing: metrics.stringSpacing)
        }
        if header.repeatClose != nil {
            var thick = Path()
            thick.move(to: CGPoint(x: measure.rect.maxX - 3, y: stringTop - 4))
            thick.addLine(to: CGPoint(x: measure.rect.maxX - 3, y: stringTop + stringsHeight + 4))
            context.stroke(thick, with: .color(theme.line), lineWidth: 2.2)
            drawRepeatDots(context: &context, theme: theme, x: measure.rect.maxX - 9,
                           stringTop: stringTop, stringsHeight: stringsHeight, stringSpacing: metrics.stringSpacing)
        }

        for beat in measure.beats {
            drawBeat(beat, context: &context, theme: theme, fretSize: fretSize,
                     stringTop: stringTop, metrics: metrics)
        }
    }

    private func drawRepeatDots(context: inout GraphicsContext, theme: TabTheme, x: CGFloat,
                                stringTop: CGFloat, stringsHeight: CGFloat, stringSpacing: CGFloat) {
        let y1 = stringTop + stringsHeight * 0.32
        let y2 = stringTop + stringsHeight * 0.68
        for y in [y1, y2] {
            let rect = CGRect(x: x - 2, y: y - 2, width: 4, height: 4)
            context.fill(Path(ellipseIn: rect), with: .color(theme.line))
        }
        _ = stringSpacing
    }

    private func drawBeat(_ beat: TabBeatFrame, context: inout GraphicsContext,
                          theme: TabTheme, fretSize: CGFloat, stringTop: CGFloat,
                          metrics: TabMetrics) {
        let isSelected = beat.beatID == selectedBeatID
        let isPlayhead = isPlaying && layout.beatFrame(atTick: playheadTick)?.beatID == beat.beatID

        if isSelected || isPlayhead {
            let color = isPlayhead ? theme.accent : theme.selection
            let rect = beat.rect.insetBy(dx: -2, dy: 0)
            let rounded = Path(roundedRect: rect, cornerRadius: 4)
            context.fill(rounded, with: .color(color.opacity(isPlayhead ? 0.18 : 0.12)))
            context.stroke(rounded, with: .color(color.opacity(0.7)), lineWidth: 1)
        }

        let trackMeasure = beat.measureIndex < track.measures.count ? track.measures[beat.measureIndex] : nil
        let modelBeat = trackMeasure?.beats.first(where: { $0.id == beat.beatID })

        // Chord name and text above the strings
        var annotationY = stringTop - 7
        if let chord = modelBeat?.chord, !chord.name.isEmpty {
            context.draw(
                Text(chord.name).font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(theme.text),
                at: CGPoint(x: beat.rect.minX + 8, y: annotationY),
                anchor: .leading
            )
            annotationY -= 11
        }
        if let text = modelBeat?.text, !text.isEmpty {
            context.draw(
                Text(text).font(.system(size: 8))
                    .foregroundStyle(theme.secondary),
                at: CGPoint(x: beat.rect.minX + 8, y: annotationY),
                anchor: .leading
            )
        }

        for note in beat.notes {
            let modelNote = modelBeat?.voices.indices.contains(note.voiceIndex) == true
                ? modelBeat?.voices[note.voiceIndex].notes.first(where: { $0.id == note.noteID })
                : nil
            let stringY = stringTop + CGFloat(note.string - 1) * metrics.stringSpacing
            let x = note.rect.minX + 9

            let display: String
            var color = theme.text
            if modelNote?.effects.isDead == true {
                display = "X"
            } else if modelNote?.isHarmonic == true {
                display = "<\(note.fret)>"
                color = theme.accent
            } else {
                display = "\(note.fret)"
            }
            if modelNote?.isTiedNote == true { color = theme.secondary }

            context.draw(
                Text(display)
                    .font(.system(size: fretSize, weight: .medium, design: .monospaced))
                    .foregroundStyle(color),
                at: CGPoint(x: x + CGFloat(note.voiceIndex) * 10, y: stringY),
                anchor: .center
            )

            if let effects = modelNote?.effects {
                var glyphs = ""
                if effects.isHammer { glyphs += "h" }
                if effects.isSlide { glyphs += "s" }
                if !effects.bendPoints.isEmpty { glyphs += "b" }
                if effects.vibrato { glyphs += "~" }
                if effects.isPalmMute { glyphs += "PM" }
                if effects.isLetRing { glyphs += "LR" }
                if effects.trill != nil { glyphs += "tr" }
                if effects.tremoloPicking != nil { glyphs += "///" }
                if effects.isTapping { glyphs += "T" }
                if effects.isSlapping { glyphs += "S" }
                if effects.isPopping { glyphs += "P" }
                if effects.isGhost { glyphs = "(" + glyphs + ")" }
                if effects.isAccentuated { glyphs += ">" }
                if effects.isHeavyAccentuated { glyphs += "^" }
                if !glyphs.isEmpty {
                    context.draw(
                        Text(glyphs).font(.system(size: max(6, fretSize * 0.62)))
                            .foregroundStyle(theme.secondary),
                        at: CGPoint(x: x + 11, y: stringY - fretSize * 0.8),
                        anchor: .leading
                    )
                }
            }

            if let modelNote, modelNote.effects.grace != nil {
                context.draw(
                    Text("g").font(.system(size: max(6, fretSize * 0.6)))
                        .foregroundStyle(theme.secondary),
                    at: CGPoint(x: x - 8, y: stringY - 6),
                    anchor: .center
                )
            }
        }

        // Stroke / pick stroke indicator
        if let stroke = modelBeat?.stroke, stroke.value > 0 {
            let glyph = stroke.direction == .up ? "↑" : "↓"
            context.draw(
                Text(glyph).font(.system(size: 8))
                    .foregroundStyle(theme.secondary),
                at: CGPoint(x: beat.rect.minX + 4, y: stringTop - 4),
                anchor: .center
            )
        }
        if let pick = modelBeat?.pickStroke {
            context.draw(
                Text(pick == .up ? "v" : "^").font(.system(size: 8))
                    .foregroundStyle(theme.secondary),
                at: CGPoint(x: beat.rect.minX + 4, y: stringTop - 12),
                anchor: .center
            )
        }
    }
}

private struct TabTheme {
    let background: Color
    let line: Color
    let text: Color
    let secondary: Color
    let accent: Color
    let selection: Color

    init(colorScheme: ColorScheme, trackColor: Color) {
        background = colorScheme == .dark ? Color(white: 0.09) : Color(white: 0.98)
        line = colorScheme == .dark ? Color(white: 0.55) : Color(white: 0.35)
        text = colorScheme == .dark ? .white : .black
        secondary = colorScheme == .dark ? Color(white: 0.6) : Color(white: 0.45)
        accent = trackColor
        selection = .blue
    }
}

extension Track {
    var swiftUIColor: Color {
        Color(red: Double(color.red) / 255.0,
              green: Double(color.green) / 255.0,
              blue: Double(color.blue) / 255.0)
    }
}

extension TabMetrics {
    func scaled(by factor: CGFloat) -> TabMetrics {
        var copy = self
        copy.stringSpacing *= factor
        copy.measurePadding *= factor
        copy.minMeasureWidth *= factor
        copy.quarterWidth *= factor
        copy.minBeatWidth *= factor
        copy.maxBeatWidth *= factor
        copy.headerHeight *= factor
        copy.annotationHeight *= factor
        copy.systemBottomPadding *= factor
        copy.leftMargin *= factor
        copy.rightMargin *= factor
        copy.gutterWidth *= factor
        return copy
    }
}
