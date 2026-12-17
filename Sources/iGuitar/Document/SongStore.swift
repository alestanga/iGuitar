import SwiftUI
import UniformTypeIdentifiers

/// File types the app can open.
enum SupportedTypes {
    static let extensions = ["tg", "gp3", "gp4", "gp5", "gpx"]

    /// Content types offered to the file picker. The explicit UTI
    /// identifiers declared in Info.plist are used rather than
    /// UTType(filenameExtension:) (which resolves ".tg" to a dynamic type
    /// and ".gpx" to the unrelated GPS format type). public.data is included
    /// as a catch-all because third-party file providers (e.g. Nextcloud)
    /// report plain/dynamic types that would otherwise grey out our files;
    /// the extension check in isSupported(url:) still filters the result.
    static var contentTypes: [UTType] {
        var types = ["app.iguitar.tuxguitar", "app.iguitar.gp3", "app.iguitar.gp4",
                     "app.iguitar.gp5", "app.iguitar.gpx"].compactMap { UTType($0) }
        types.append(.data)
        return types
    }

    static func isSupported(url: URL) -> Bool {
        extensions.contains(url.pathExtension.lowercased())
    }
}

@MainActor
final class SongStore: ObservableObject {
    @Published private(set) var song: Song?
    @Published var selectedTrackIndex = 0
    @Published var selectedBeatID: UUID?
    @Published var errorMessage: String?
    @Published var isImporting = false
    @Published var zoomLevel: CGFloat = 1

    var selectedTrack: Track? {
        guard let song, song.tracks.indices.contains(selectedTrackIndex) else { return nil }
        return song.tracks[selectedTrackIndex]
    }

    var measureHeaders: [MeasureHeader] { song?.measureHeaders ?? [] }

    /// Loads a song from a URL. Returns the song on success.
    @discardableResult
    func load(url: URL) -> Song? {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            guard SupportedTypes.isSupported(url: url) else {
                throw ImportError.unsupportedType(url.pathExtension)
            }
            let data = try Data(contentsOf: url)
            let song = try SongImporter.read(data: data, fileExtension: url.pathExtension)
            self.song = song
            selectedTrackIndex = 0
            selectedBeatID = nil
            errorMessage = nil
            return song
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func selectTrack(_ index: Int) {
        guard let song, song.tracks.indices.contains(index) else { return }
        selectedTrackIndex = index
        selectedBeatID = nil
    }

    func clearSelection() { selectedBeatID = nil }

    /// Beat at a given absolute tick on the selected track.
    func beat(atTick tick: Int) -> Beat? {
        guard let track = selectedTrack else { return nil }
        guard let measure = track.measures.last(where: { $0.startTick <= tick }) else { return nil }
        return measure.beats.last { $0.start <= tick - measure.startTick } ?? measure.beats.first
    }

    func selectPreviousBeat() {
        guard let track = selectedTrack,
              let measure = track.measures.last(where: { m in
                  m.beats.contains { $0.id == selectedBeatID }
              }),
              let index = measure.beats.firstIndex(where: { $0.id == selectedBeatID }) else {
            selectFirstBeat()
            return
        }
        if index > 0 {
            selectedBeatID = measure.beats[index - 1].id
        } else if let previousMeasure = track.measures.last(where: { $0.startTick < measure.startTick }) {
            selectedBeatID = previousMeasure.beats.last?.id
        }
    }

    func selectNextBeat() {
        guard let track = selectedTrack,
              let measure = track.measures.last(where: { m in
                  m.beats.contains { $0.id == selectedBeatID }
              }),
              let index = measure.beats.firstIndex(where: { $0.id == selectedBeatID }) else {
            selectFirstBeat()
            return
        }
        if index + 1 < measure.beats.count {
            selectedBeatID = measure.beats[index + 1].id
        } else if let nextMeasure = track.measures.first(where: { $0.startTick > measure.startTick }) {
            selectedBeatID = nextMeasure.beats.first?.id
        }
    }

    func selectFirstBeat() {
        selectedBeatID = selectedTrack?.measures.first?.beats.first?.id
    }
}

enum ImportError: LocalizedError {
    case unsupportedType(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedType(let ext):
            return ext.isEmpty
                ? "The file has no extension, so its format cannot be determined."
                : "Unsupported file type: .\(ext). Open .tg, .gp3, .gp4, .gp5 or .gpx files."
        }
    }
}
