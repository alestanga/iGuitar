import AVFoundation
import Combine
import Darwin

/// Plays a song with a small built-in plucked-string synth, so no soundfont
/// asset is required. Drums are synthesized as well.
@MainActor
final class PlaybackEngine: ObservableObject {
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var currentTick: Int = 0
    @Published private(set) var totalTime: Double = 0

    private let engine = AVAudioEngine()
    private var players: [AVAudioPlayerNode] = []
    private let sampleRate = 44_100.0
    private var format: AVAudioFormat?
    private var isPrepared = false

    private struct BufferKey: Hashable {
        var pitch: Int
        var isPercussion: Bool
    }
    private var bufferCache: [BufferKey: AVAudioPCMBuffer] = [:]

    private var events: [PlaybackEvent] = []
    private var timeline: SongTimeline?
    private var nextEventIndex = 0
    private var scheduledThrough: Double = 0

    /// Host time corresponding to song time `startSongTime` when playback began.
    private var anchorHostTime: UInt64 = 0
    private var startSongTime: Double = 0
    private var positionTick: Int = 0
    private var timer: Timer?
    private let scheduleAhead = 1.5
    private let startupLead = 0.12

    func load(song: Song) {
        timeline = SongTimeline(song: song)
        totalTime = timeline?.totalSeconds ?? 0
        events = SongSequencer.events(for: song)
    }

    func togglePlayPause(song: Song) {
        if isPlaying {
            pause()
        } else {
            play(song: song, fromTick: currentTick)
        }
    }

    func play(song: Song, fromTick: Int = 0) {
        stop(keepPosition: true)
        guard !song.isEmpty else { return }
        load(song: song)
        guard let timeline = timeline, !events.isEmpty else { return }
        prepareEngine()
        do {
            try engine.start()
        } catch {
            return
        }
        for player in players { player.play() }

        positionTick = max(0, min(fromTick, timeline.totalTicks))
        startSongTime = timeline.time(atTick: positionTick)
        scheduledThrough = startSongTime
        nextEventIndex = events.firstIndex { timeline.time(atTick: $0.tick) >= startSongTime }
            ?? events.endIndex
        anchorHostTime = mach_absolute_time() + AVAudioTime.hostTime(forSeconds: startupLead)

        isPlaying = true
        currentTime = startSongTime
        currentTick = positionTick
        scheduleWindow()
        startTimer()
    }

    func pause() {
        guard isPlaying else { return }
        positionTick = currentTick
        players.forEach { $0.stop() }
        isPlaying = false
        stopTimer()
    }

    func stop(keepPosition: Bool = false) {
        players.forEach { $0.stop() }
        isPlaying = false
        stopTimer()
        if !keepPosition {
            currentTime = 0
            currentTick = 0
            positionTick = 0
        }
    }

    func seek(song: Song, toTick tick: Int) {
        let wasPlaying = isPlaying
        stop(keepPosition: true)
        let clamped = max(0, min(tick, timeline?.totalTicks ?? tick))
        currentTick = clamped
        positionTick = clamped
        currentTime = timeline?.time(atTick: clamped) ?? 0
        if wasPlaying { play(song: song, fromTick: clamped) }
    }

    // MARK: - Scheduling

    private func scheduleWindow() {
        guard let timeline = timeline, isPlaying else { return }
        let nowSeconds = songTimeNow()
        let horizon = nowSeconds + scheduleAhead

        while nextEventIndex < events.count {
            let event = events[nextEventIndex]
            let eventTime = timeline.time(atTick: event.tick)
            if eventTime > horizon { break }
            nextEventIndex += 1
            if eventTime < scheduledThrough - 0.05 { continue }
            schedule(event, at: eventTime)
        }
        scheduledThrough = max(scheduledThrough, horizon)
        if nowSeconds >= totalTime {
            finish()
        }
    }

    private func schedule(_ event: PlaybackEvent, at time: Double) {
        guard let buffer = buffer(for: event.pitch, isPercussion: event.isPercussion) else { return }
        let offset = max(0, time - startSongTime)
        let hostTime = anchorHostTime + AVAudioTime.hostTime(forSeconds: offset)
        let target = AVAudioTime(hostTime: hostTime)
        let player = players[velocityBucket(event.velocity)]
        player.scheduleBuffer(buffer, at: target, options: [], completionHandler: nil)
    }

    private func velocityBucket(_ velocity: Int) -> Int {
        if velocity < 60 { return 0 }
        if velocity < 100 { return 1 }
        return 2
    }

    private func songTimeNow() -> Double {
        let now = mach_absolute_time()
        let start = AVAudioTime.seconds(forHostTime: anchorHostTime)
        let current = AVAudioTime.seconds(forHostTime: now)
        return max(startSongTime, startSongTime + (current - start))
    }

    private func finish() {
        players.forEach { $0.stop() }
        isPlaying = false
        stopTimer()
        currentTick = timeline?.totalTicks ?? 0
        currentTime = totalTime
    }

    // MARK: - Timer

    private func startTimer() {
        stopTimer()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying else { return }
                let time = self.songTimeNow()
                self.currentTime = min(time, self.totalTime)
                self.currentTick = self.timeline?.tick(atTime: time) ?? 0
                self.scheduleWindow()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: - Audio setup

    private func prepareEngine() {
        guard !isPrepared else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(true)

        guard let monoFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else {
            return
        }
        format = monoFormat
        let volumes: [Float] = [0.45, 0.7, 1.0]
        for index in 0..<3 {
            let player = AVAudioPlayerNode()
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: monoFormat)
            player.volume = volumes[index]
            players.append(player)
        }
        engine.mainMixerNode.outputVolume = 0.85
        engine.prepare()
        isPrepared = true
    }

    // MARK: - Synthesis

    private func buffer(for pitch: Int, isPercussion: Bool) -> AVAudioPCMBuffer? {
        let key = BufferKey(pitch: pitch, isPercussion: isPercussion)
        if let cached = bufferCache[key] { return cached }
        guard let format else { return nil }
        let samples = isPercussion
            ? ToneSynth.drum(key: pitch, sampleRate: sampleRate)
            : ToneSynth.pluck(midi: pitch, sampleRate: sampleRate)
        guard let generated = Self.makeBuffer(samples: samples, format: format) else { return nil }
        bufferCache[key] = generated
        return generated
    }

    private static func makeBuffer(samples: [Float], format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: format,
                                            frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress {
                channel.update(from: base, count: samples.count)
            }
        }
        return buffer
    }

}
