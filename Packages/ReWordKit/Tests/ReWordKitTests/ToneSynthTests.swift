import Foundation
import Testing
@testable import ReWordKit

@Suite struct ToneSynthTests {
    private func le16(_ d: Data, _ o: Int) -> Int { Int(d[o]) | Int(d[o + 1]) << 8 }
    private func le32(_ d: Data, _ o: Int) -> Int { le16(d, o) | le16(d, o + 2) << 16 }

    @Test func tonesAreAPerfectFourthApart() {
        #expect(abs(FeedbackTone.success.frequency / FeedbackTone.start.frequency - 4.0 / 3.0) < 1e-9)
        #expect(abs(FeedbackTone.start.frequency / FeedbackTone.failure.frequency - 4.0 / 3.0) < 1e-9)
    }

    @Test func wavHeaderDescribesMono16BitPCM() {
        let wav = ToneSynth.wav(frequency: 880, duration: 0.09, sampleRate: 44_100)
        #expect(String(decoding: wav[0..<4], as: UTF8.self) == "RIFF")
        #expect(String(decoding: wav[8..<12], as: UTF8.self) == "WAVE")
        #expect(String(decoding: wav[12..<16], as: UTF8.self) == "fmt ")
        #expect(le16(wav, 20) == 1)        // PCM
        #expect(le16(wav, 22) == 1)        // mono
        #expect(le32(wav, 24) == 44_100)   // sample rate
        #expect(le16(wav, 34) == 16)       // bits per sample
        #expect(String(decoding: wav[36..<40], as: UTF8.self) == "data")
        #expect(le32(wav, 40) == 3_969 * 2)
        #expect(wav.count == 44 + 3_969 * 2)
        #expect(le32(wav, 4) == wav.count - 8)
    }

    @Test func samplesHaveRequestedPitch() {
        let s = ToneSynth.samples(frequency: 880, duration: 0.09, volume: 0.25, sampleRate: 44_100)
        var crossings = 0
        for i in 1..<s.count where (s[i - 1] < 0) != (s[i] < 0) { crossings += 1 }
        let measured = Double(crossings) / 2 / 0.09
        #expect(abs(measured - 880) / 880 < 0.03)
    }

    @Test func toneIsSoftAndClickFree() {
        let s = ToneSynth.samples(frequency: 1320, duration: 0.09, volume: 0.25, sampleRate: 44_100)
        let peak = s.map { abs(Int($0)) }.max() ?? 0
        #expect(peak > 0)
        #expect(peak <= Int(0.25 * 32_767) + 1)
        #expect(abs(Int(s.first!)) < 200)
        #expect(abs(Int(s.last!)) < 200)
    }
}
