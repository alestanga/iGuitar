import SwiftUI

/// Bottom transport controls: play/pause, stop, seek and time display.
struct TransportBar: View {
    @ObservedObject var playback: PlaybackEngine
    let hasSong: Bool

    var onPlayPause: () -> Void
    var onStop: () -> Void
    var onBack: () -> Void
    var onForward: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Button(action: onBack) {
                Image(systemName: "backward.end.fill")
                    .frame(width: 40, height: 40)
            }
            .accessibilityLabel("Previous measure")

            Button(action: onPlayPause) {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title2)
                    .frame(width: 48, height: 44)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")

            Button(action: onStop) {
                Image(systemName: "stop.fill")
                    .frame(width: 40, height: 40)
            }
            .accessibilityLabel("Stop")

            Button(action: onForward) {
                Image(systemName: "forward.end.fill")
                    .frame(width: 40, height: 40)
            }
            .accessibilityLabel("Next measure")

            Spacer()

            Text("\(timeString(playback.currentTime)) / \(timeString(playback.totalTime))")
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(.secondary)
                .monospacedDigit()

            if !hasSong {
                Text("No song loaded")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(.bar)
        .disabled(!hasSong)
    }

    private func timeString(_ time: Double) -> String {
        guard time.isFinite, time > 0 else { return "0:00" }
        let total = Int(time.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
