#if targetEnvironment(simulator)
import AVFoundation
import Foundation

@MainActor
final class SimulatorAlarmSound {
    private var player: AVAudioPlayer?

    func play() throws {
        stop()
        let player = try AVAudioPlayer(data: Self.beep)
        player.numberOfLoops = -1
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, options: .mixWithOthers)
        try session.setActive(true)
        guard player.play() else {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw CocoaError(.fileReadCorruptFile)
        }
        self.player = player
    }

    func stop() {
        guard let player else { return }
        player.stop()
        self.player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private static let beep: Data = {
        let sampleRate: UInt32 = 22_050
        let sampleCount = Int(sampleRate) * 2
        let payloadBytes = UInt32(sampleCount * MemoryLayout<Int16>.size)

        var wave = Data("RIFF".utf8)
        wave.appendLittleEndian(36 + payloadBytes)
        wave.append(contentsOf: "WAVEfmt ".utf8)
        wave.appendLittleEndian(UInt32(16))
        wave.appendLittleEndian(UInt16(1))
        wave.appendLittleEndian(UInt16(1))
        wave.appendLittleEndian(sampleRate)
        wave.appendLittleEndian(sampleRate * 2)
        wave.appendLittleEndian(UInt16(2))
        wave.appendLittleEndian(UInt16(16))
        wave.append(contentsOf: "data".utf8)
        wave.appendLittleEndian(payloadBytes)

        for index in 0..<sampleCount {
            let time = Double(index) / Double(sampleRate)
            let pulse = time < 0.8 ? time.truncatingRemainder(dividingBy: 0.36) : 1
            let envelope = max(0, min(pulse / 0.015, (0.16 - pulse) / 0.025, 1))
            let sample = sin(time * 760 * 2 * .pi) * envelope
            wave.appendLittleEndian(Int16(sample * 5_000))
        }
        return wave
    }()
}

private extension Data {
    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        var encoded = value.littleEndian
        Swift.withUnsafeBytes(of: &encoded) { append(contentsOf: $0) }
    }
}
#endif
