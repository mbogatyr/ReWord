import Foundation

/// Short feedback tones: success is a perfect fourth (4:3) above start, failure a fourth below it.
public enum FeedbackTone: Sendable, CaseIterable {
    case start, success, failure

    public var frequency: Double {
        switch self {
        case .start: 880                    // A5
        case .success: 880 * 4 / 3          // D6
        case .failure: 880 * 3 / 4          // E5
        }
    }
}

/// Synthesizes a soft sine "blip" (fast attack, exponential decay, faded tail) as 16-bit mono PCM.
public enum ToneSynth {
    public static func samples(frequency: Double, duration: Double = 0.09, volume: Double = 0.25,
                               sampleRate: Int = 44_100) -> [Int16] {
        let count = Int((duration * Double(sampleRate)).rounded())
        guard count > 0 else { return [] }
        let attack = max(1, Int(0.005 * Double(sampleRate)))
        let release = max(1, Int(0.015 * Double(sampleRate)))
        return (0..<count).map { i in
            let t = Double(i) / Double(sampleRate)
            var envelope = exp(-t * 30)                                   // natural decay
            if i < attack { envelope *= Double(i) / Double(attack) }      // no click at the start
            let tail = count - 1 - i
            if tail < release { envelope *= Double(tail) / Double(release) } // no click at the end
            let value = sin(2 * .pi * frequency * t) * envelope * volume
            return Int16((value * 32_767).rounded())
        }
    }

    public static func wav(frequency: Double, duration: Double = 0.09, volume: Double = 0.25,
                           sampleRate: Int = 44_100) -> Data {
        let pcm = samples(frequency: frequency, duration: duration, volume: volume, sampleRate: sampleRate)
        let dataSize = pcm.count * 2
        var d = Data(capacity: 44 + dataSize)
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + dataSize)
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16)
        u16(1); u16(1); u32(sampleRate); u32(sampleRate * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(dataSize)
        for s in pcm { withUnsafeBytes(of: s.littleEndian) { d.append(contentsOf: $0) } }
        return d
    }
}
