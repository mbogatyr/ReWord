import AppKit
import ReWordKit

/// Plays the short start/success/failure tones (synthesized once, kept in memory).
@MainActor
final class SoundPlayer {
    private let sounds: [FeedbackTone: NSSound] = Dictionary(uniqueKeysWithValues:
        FeedbackTone.allCases.compactMap { tone in
            NSSound(data: ToneSynth.wav(frequency: tone.frequency)).map { (tone, $0) }
        })

    func play(_ tone: FeedbackTone) {
        guard let sound = sounds[tone] else { return }
        if sound.isPlaying { sound.stop() }
        sound.play()
    }

    func play(for event: RunEvent) {
        switch event {
        case .started: play(.start)
        case .succeeded: play(.success)
        case .failed(message: _): play(.failure)
        }
    }
}
