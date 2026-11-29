import AVFoundation
import Foundation
import UserNotifications

/// Countdown beeps and the end-of-rest ring, synthesised in code (no bundled audio files).
///
/// Uses the `.playback` audio category so it is heard with the silent switch on, mixed over your music
/// (which is briefly ducked). The ring is also written to Library/Sounds so the Lock Screen notification
/// can use the same sound.
@MainActor
enum RestSound {
    nonisolated static let ringFileName = "tamrin-ring.wav"
    private static var player: AVAudioPlayer?
    private static var deactivateTask: Task<Void, Never>?

    private static let beepData = wav(tones: [Tone(frequencies: [880], duration: 0.14, decay: 18)])
    private static let ringData = wav(tones: [
        Tone(frequencies: [1046.5, 1568], duration: 0.55, decay: 5),
        Tone(frequencies: [1318.5, 1975.5], duration: 0.9, decay: 3.5),
    ])

    static func beep() { play(beepData, length: 0.2) }
    static func ring() { play(ringData, length: 1.6) }

    /// Makes the ring available to notifications. Call once at launch.
    static func installNotificationSound() {
        guard let dir = try? FileManager.default.url(for: .libraryDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Sounds", isDirectory: true) else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(ringFileName)
        if !FileManager.default.fileExists(atPath: url.path) { try? ringData.write(to: url) }
    }

    private static func play(_ data: Data, length: Double) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, options: [.mixWithOthers, .duckOthers])
        try? session.setActive(true)
        player = try? AVAudioPlayer(data: data)
        player?.volume = 1
        player?.play()
        deactivateTask?.cancel()
        deactivateTask = Task {
            try? await Task.sleep(for: .seconds(length + 0.3))
            guard !Task.isCancelled else { return }
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    // MARK: Synthesis (16-bit mono PCM WAV)

    struct Tone {
        var frequencies: [Double]
        var duration: Double
        /// Exponential decay rate (higher = shorter, more percussive).
        var decay: Double
    }

    static func wav(tones: [Tone], sampleRate: Double = 44_100) -> Data {
        var samples: [Int16] = []
        for tone in tones {
            let count = Int(tone.duration * sampleRate)
            for i in 0..<count {
                let t = Double(i) / sampleRate
                let attack = min(1, t / 0.005)                         // 5 ms fade-in avoids clicks
                let envelope = attack * exp(-tone.decay * t)
                let wave = tone.frequencies.enumerated().reduce(0.0) { acc, item in
                    acc + sin(2 * .pi * item.element * t) / Double(item.offset + 1)
                }
                let normalised = wave / Double(tone.frequencies.count)
                samples.append(Int16(max(-1, min(1, normalised * envelope * 0.9)) * Double(Int16.max)))
            }
        }
        var data = Data()
        func append<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        let byteCount = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); append(36 + byteCount)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(sampleRate)); append(UInt32(sampleRate) * 2); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(byteCount)
        for s in samples { append(s) }
        return data
    }
}
