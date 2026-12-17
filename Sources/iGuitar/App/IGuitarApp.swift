import SwiftUI

@main
struct IGuitarApp: App {
    @StateObject private var store = SongStore()
    @StateObject private var playback = PlaybackEngine()

    var body: some Scene {
        WindowGroup {
            ContentView(store: store, playback: playback)
        }
        .commands {
            AppCommands(store: store, playback: playback)
        }
    }
}

/// Menu bar shown on iPadOS when a hardware keyboard is attached.
private struct AppCommands: Commands {
    @ObservedObject var store: SongStore
    @ObservedObject var playback: PlaybackEngine

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open…") { store.isImporting = true }
                .keyboardShortcut("o", modifiers: .command)
        }

        CommandMenu("Playback") {
            Button(playback.isPlaying ? "Pause" : "Play") {
                if let song = store.song {
                    playback.togglePlayPause(song: song)
                }
            }
            .keyboardShortcut("p", modifiers: .command)
            .disabled(store.song == nil)

            Button("Stop") { playback.stop() }
                .disabled(store.song == nil)
        }

        CommandMenu("View") {
            Button("Zoom In") { store.zoomLevel = min(3, store.zoomLevel + 0.2) }
                .keyboardShortcut("=", modifiers: .command)

            Button("Zoom Out") { store.zoomLevel = max(0.6, store.zoomLevel - 0.2) }
                .keyboardShortcut("-", modifiers: .command)

            Button("Actual Size") { store.zoomLevel = 1 }
                .keyboardShortcut("0", modifiers: .command)
        }
    }
}
