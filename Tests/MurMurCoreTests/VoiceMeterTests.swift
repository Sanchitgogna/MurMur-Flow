import Foundation
import Testing

@testable import MurMurCore

@Suite struct VoiceMeterTests {
    static let speech: [Float] = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Resources/sample.wav")
        let raw = try! Data(contentsOf: url)
        let start = raw.range(of: Data("data".utf8))!.upperBound + 4
        return raw[start...].withUnsafeBytes { bytes in
            (0..<bytes.count / 2).map {
                Float(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))) / 32_768
            }
        }
    }()

    private func tone(_ frequency: Float, seconds: Float, amplitude: Float) -> [Float] {
        (0..<Int(seconds * 16_000)).map { amplitude * sin(2 * .pi * frequency * Float($0) / 16_000) }
    }

    /// A seeded generator, so the noise tests give the same answer every run.
    private struct Noise {
        var state: UInt64 = 7
        mutating func next(_ amplitude: Float) -> Float {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return (Float(state >> 40) / Float(1 << 24) * 2 - 1) * amplitude
        }
    }

    @Test func tickRate() {
        var meter = VoiceMeter()
        #expect(meter.process(Self.speech).count == 220)  // 11 s at 20 a second
    }

    @Test func chunkSizeDoesNotMatter() {
        var whole = VoiceMeter()
        var pieces = VoiceMeter()
        let expected = whole.process(Self.speech)
        var got: [VoiceTick] = []
        for start in stride(from: 0, to: Self.speech.count, by: 777) {
            got += pieces.process(Self.speech[start..<min(start + 777, Self.speech.count)])
        }
        #expect(got == expected)
    }

    @Test func vowelsRiseAndBreathFalls() {
        var meter = VoiceMeter()
        let vowel = meter.process(tone(300, seconds: 0.5, amplitude: 0.1)).last!
        #expect(vowel.rise > 0.7 && vowel.fall < 0.05)
        meter = VoiceMeter()
        let hiss = meter.process(tone(5_000, seconds: 0.5, amplitude: 0.1)).last!
        #expect(hiss.fall > 0.7 && hiss.rise < 0.3)
    }

    @Test func quietAndLoudSpeechFillTheLineAlike() {
        func average(_ gain: Float) -> Float {
            var meter = VoiceMeter()
            let ticks = meter.process(Self.speech.map { $0 * gain })
            return ticks.map(\.rise).reduce(0, +) / Float(ticks.count)
        }
        #expect(abs(average(1) - average(0.08)) < 0.12)
    }

    @Test func roomNoiseIsNotSpeech() {
        var meter = VoiceMeter()
        var noise = Noise()
        var smoothed: Float = 0
        let fan = (0..<96_000).map { _ in
            smoothed += (noise.next(0.2) - smoothed) * 0.05
            return smoothed * 0.6
        }
        _ = meter.process(fan)
        #expect(meter.speechSeconds < 0.2)

        meter = VoiceMeter()
        #expect(meter.process([Float](repeating: 0, count: 16_000)).allSatisfy { $0 == .silence })
    }

    @Test func countsSpeech() {
        var meter = VoiceMeter()
        _ = meter.process(Self.speech)
        #expect(meter.speechSeconds > 4 && meter.speechSeconds < 9)
    }
}
