import SwiftUI

struct ContentView: View {
    @StateObject private var store = SongStore()
    @StateObject private var playback = PlaybackEngine()
    @State private var zoom: CGFloat = 1
    @FocusState private var keyFocus: Bool

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            if let song = store.song, let track = store.selectedTrack {
                TablatureView(
                    track: track,
                    headers: song.measureHeaders,
                    selectedBeatID: store.selectedBeatID,
                    playheadTick: playback.currentTick,
                    isPlaying: playback.isPlaying,
                    zoom: $zoom,
                    onSelectBeat: { beat in
                        store.selectedBeatID = beat.beatID
                    },
                    onPlayFromBeat: { beat in
                        playback.play(song: song, fromTick: beat.startTick)
                    },
                    onPlayFromMeasure: { measure in
                        playback.play(song: song, fromTick: measure.startTick)
                    }
                )
                Divider()
                TransportBar(
                    playback: playback,
                    hasSong: true,
                    onPlayPause: togglePlayback,
                    onStop: { playback.stop() },
                    onBack: { seekMeasure(-1) },
                    onForward: { seekMeasure(1) }
                )
            } else {
                emptyState
            }
        }
        .fileImporter(
            isPresented: $store.isImporting,
            allowedContentTypes: SupportedTypes.contentTypes,
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first { open(url) }
            case .failure(let error):
                store.errorMessage = error.localizedDescription
            }
        }
        .alert("Could not open file", isPresented: errorBinding) {
            Button("OK") { store.errorMessage = nil }
        } message: {
            Text(store.errorMessage ?? "")
        }
        .onOpenURL { url in
            open(url)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            open(url)
            return true
        }
        .focusable()
        .focused($keyFocus)
        .onKeyPress(phases: .down) { press in
            handleKey(press)
        }
        .onAppear { keyFocus = true }
        .simultaneousGesture(
            TapGesture().onEnded { keyFocus = true }
        )
    }

    // MARK: - Sections

    private var topBar: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(store.song?.name.isEmpty == false ? (store.song?.name ?? "") : "iGuitar")
                    .font(.headline)
                    .lineLimit(1)
                if let artist = store.song?.artist, !artist.isEmpty {
                    Text(artist)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            if let song = store.song, !song.tracks.isEmpty {
                Menu {
                    ForEach(song.tracks.indices, id: \.self) { index in
                        let track = song.tracks[index]
                        Button {
                            store.selectTrack(index)
                        } label: {
                            if index == store.selectedTrackIndex {
                                Label("\(track.name)  (\(track.tuningName))", systemImage: "checkmark")
                            } else {
                                Text("\(track.name)  (\(track.tuningName))")
                            }
                        }
                    }
                } label: {
                    Label(store.selectedTrack?.name ?? "Track", systemImage: "music.note.list")
                        .lineLimit(1)
                }
                .buttonStyle(.bordered)
            }

            Button {
                store.isImporting = true
            } label: {
                Label("Open", systemImage: "folder")
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "guitars")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)
            Text("Open a TuxGuitar or Guitar Pro file")
                .font(.title3)
            Text("Supported formats: .tg, .gp3, .gp4, .gp5, .gpx")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button("Choose File…") {
                store.isImporting = true
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { store.errorMessage != nil },
            set: { shown in if !shown { store.errorMessage = nil } }
        )
    }

    // MARK: - Actions

    private func open(_ url: URL) {
        guard let song = store.load(url: url) else { return }
        playback.stop()
        playback.load(song: song)
        zoom = 1
    }

    private func togglePlayback() {
        guard let song = store.song else { return }
        playback.togglePlayPause(song: song)
    }

    private func seekMeasure(_ delta: Int) {
        guard let song = store.song else { return }
        let timeline = SongTimeline(song: song)
        guard let index = timeline.measureIndex(atTick: playback.currentTick) else { return }
        let target = max(0, min(song.measureHeaders.count - 1, index + delta))
        let tick = timeline.segments.indices.contains(target) ? timeline.segments[target].startTick : 0
        playback.seek(song: song, toTick: tick)
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        if press.modifiers.contains(.command) {
            switch press.characters.lowercased() {
            case "o":
                store.isImporting = true
                return .handled
            case "p":
                togglePlayback()
                return .handled
            case "+", "=":
                zoom = min(3, zoom + 0.2)
                return .handled
            case "-":
                zoom = max(0.6, zoom - 0.2)
                return .handled
            case "0":
                zoom = 1
                return .handled
            default:
                return .ignored
            }
        }

        if press.characters == "+" || press.characters == "=" {
            zoom = min(3, zoom + 0.2)
            return .handled
        }
        if press.characters == "-" {
            zoom = max(0.6, zoom - 0.2)
            return .handled
        }

        switch press.key {
        case .space:
            togglePlayback()
            return .handled
        case .escape:
            playback.stop()
            return .handled
        case .leftArrow:
            if press.modifiers.contains(.shift) {
                seekMeasure(-1)
            } else {
                store.selectPreviousBeat()
            }
            return .handled
        case .rightArrow:
            if press.modifiers.contains(.shift) {
                seekMeasure(1)
            } else {
                store.selectNextBeat()
            }
            return .handled
        case .upArrow:
            store.selectTrack(store.selectedTrackIndex - 1)
            return .handled
        case .downArrow:
            store.selectTrack(store.selectedTrackIndex + 1)
            return .handled
        default:
            return .ignored
        }
    }
}
