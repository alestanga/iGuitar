import Foundation

/// Small offline synthesizer used for playback. Pure math with no audio
/// framework dependencies, so it can be tested on any platform.
enum ToneSynth {
    /// Karplus-Strong plucked string. Returns mono samples in -1...1.
    static func pluck(midi: Int, sampleRate: Double) -> [Float] {
        guard midi >= 0, midi < 128 else { return [] }
        let frequency = 440.0 * pow(2.0, Double(midi - 69) / 12.0)
        guard frequency > 20, frequency < sampleRate / 2 else { return [] }

        let duration: Double = midi < 45 ? 3.4 : (midi < 60 ? 2.8 : 2.1)
        let frameCount = Int(duration * sampleRate)
        guard frameCount > 0 else { return [] }

        let delay = max(2, Int(sampleRate / frequency))
        var ring = [Float](repeating: 0, count: delay)
        var seed = UInt64(truncatingIfNeeded: midi &* 2654435761) | 1
        for index in 0..<delay {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            ring[index] = Float((seed >> 33) & 0xFFFF) / 32768.0 - 1.0
        }

        var output = [Float](repeating: 0, count: frameCount)
        let attack = Int(0.004 * sampleRate)
        let release = Int(0.15 * sampleRate)
        let decay: Float = 0.9965
        var index = 0
        for frame in 0..<frameCount {
            let current = ring[index]
            let next = ring[(index + 1) % delay]
            ring[index] = decay * 0.5 * (current + next)

            var envelope: Float = 1.0
            if frame < attack { envelope = Float(frame) / Float(max(1, attack)) }
            let remaining = frameCount - frame
            if remaining < release { envelope *= Float(remaining) / Float(max(1, release)) }
            output[frame] = current * 0.55 * envelope
            index = (index + 1) % delay
        }
        return output
    }

    /// Simple synthesized drum kit keyed by General MIDI percussion note.
    static func drum(key: Int, sampleRate: Double) -> [Float] {
        let duration: Double
        switch key {
        case 35, 36: duration = 0.5             // kicks
        case 38, 40: duration = 0.3             // snares
        case 42, 44: duration = 0.1             // closed hats
        case 46: duration = 0.5                 // open hat
        case 49, 57, 52, 55: duration = 0.9     // crash / ride / china / splash
        case 41, 43, 45, 47, 48, 50: duration = 0.5 // toms
        default: duration = 0.25
        }
        let frameCount = Int(duration * sampleRate)
        guard frameCount > 0 else { return [] }

        var output = [Float](repeating: 0, count: frameCount)
        var seed = UInt64(truncatingIfNeeded: key &* 2654435761) | 1
        var phase = 0.0
        for frame in 0..<frameCount {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let noise = Float((seed >> 33) & 0xFFFF) / 32768.0 - 1.0
            let time = Double(frame) / sampleRate
            let progress = Double(frame) / Double(frameCount)
            var sample: Float = 0

            switch key {
            case 35, 36:
                let frequency = 120.0 * exp(-time * 18.0) + 45.0
                phase += 2.0 * Double.pi * frequency / sampleRate
                sample = Float(sin(phase)) * Float(exp(-time * 7.0))
            case 38, 40:
                phase += 2.0 * Double.pi * 185.0 / sampleRate
                sample = noise * Float(exp(-time * 14.0)) * 0.7
                    + Float(sin(phase)) * Float(exp(-time * 20.0)) * 0.3
            case 42, 44:
                sample = noise * Float(exp(-time * 45.0)) * 0.4
            case 46:
                sample = noise * Float(exp(-time * 8.0)) * 0.4
            case 49, 57, 52, 55:
                sample = noise * Float(exp(-time * 3.0)) * 0.35
            case 41, 43, 45, 47, 48, 50:
                let frequency = 180.0 * exp(-time * 9.0) + 70.0
                phase += 2.0 * Double.pi * frequency / sampleRate
                sample = Float(sin(phase)) * Float(exp(-time * 9.0))
            default:
                sample = noise * Float(exp(-time * 18.0)) * 0.4
            }

            let fade = progress > 0.9 ? Float((1.0 - progress) / 0.1) : 1.0
            output[frame] = sample * fade
        }
        return output
    }
}
