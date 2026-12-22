import Foundation

/// One column of the voice line.
///
/// `rise` is voiced sound (vowels, hums), `fall` is breath sound (s, t, f, sh). Both run 0...1.
/// Drawn above and below a baseline they give each word its own outline, the way ascenders and
/// descenders do in type.
public struct VoiceTick: Equatable, Sendable {
    public var rise: Float
    public var fall: Float

    public init(rise: Float, fall: Float) {
        self.rise = rise
        self.fall = fall
    }

    public static let silence = VoiceTick(rise: 0, fall: 0)
}

/// Turns 16 kHz mono samples into `VoiceTick`s.
///
/// Two band filters measure the voice, and each band is scaled against the room's own noise floor
/// and the speaker's own loudness. A whisper and a shout both fill the line; a fan does not move it.
public struct VoiceMeter: Sendable {
    public static let sampleRate = 16_000
    /// One tick every 50 ms: slow enough to read as words, quick enough to feel attached to the voice.
    public static let tickSeconds = 0.05

    private static let hop = 160  // 10 ms
    private static let hopsPerTick = 5

    private var voiced = Band(low: 120, high: 1_000)
    private var breath = Band(low: 3_000, high: 7_000)
    private var hopFill = 0
    private var hopInTick = 0
    private var peak = VoiceTick.silence
    private var sum = VoiceTick.silence
    private var speechHops = 0

    /// The level right now, for anything that should react faster than a tick.
    public private(set) var now = VoiceTick.silence

    /// Seconds of audio so far that stood clear of the room noise.
    public var speechSeconds: Double { Double(speechHops * Self.hop) / Double(Self.sampleRate) }

    public init() {}

    /// Feeds samples in and returns the ticks completed by them, oldest first.
    public mutating func process(_ samples: some Sequence<Float>) -> [VoiceTick] {
        var ticks: [VoiceTick] = []
        for sample in samples {
            voiced.push(sample)
            breath.push(sample)
            hopFill += 1
            guard hopFill == Self.hop else { continue }
            hopFill = 0

            let voicedDB = voiced.endHop(count: Self.hop)
            let breathDB = breath.endHop(count: Self.hop)
            // Vowels leak into the breath band. Only count breath when it rivals the voice.
            let share = smoothstep(-22, -4, breathDB - voicedDB)
            now = VoiceTick(rise: voiced.level, fall: breath.level * share)
            if now.rise > 0.12 || now.fall > 0.25 { speechHops += 1 }

            peak.rise = max(peak.rise, now.rise)
            peak.fall = max(peak.fall, now.fall)
            sum.rise += now.rise
            sum.fall += now.fall
            hopInTick += 1
            if hopInTick == Self.hopsPerTick {
                // Halfway between peak and average keeps short consonants without flattening vowels.
                let n = Float(Self.hopsPerTick)
                ticks.append(VoiceTick(rise: (peak.rise + sum.rise / n) / 2, fall: (peak.fall + sum.fall / n) / 2))
                peak = .silence
                sum = .silence
                hopInTick = 0
            }
        }
        return ticks
    }
}

private func smoothstep(_ low: Float, _ high: Float, _ x: Float) -> Float {
    let t = min(max((x - low) / (high - low), 0), 1)
    return t * t * (3 - 2 * t)
}

/// A band-pass filter with a level meter that adapts to the room and the speaker.
private struct Band: Sendable {
    private var highPass: Biquad
    private var lowPass: Biquad
    private var energy: Float = 0

    /// The last 3 s of levels. Their minimum is the room: nobody talks for 3 s without a gap.
    private var recent = [Float](repeating: .greatestFiniteMagnitude, count: 300)
    private var cursor = 0
    private var hops = 0
    private var ceiling: Float = -34
    private var envelope: Float = 0

    /// Squaring-ish curve: decibels alone make every vowel look equally tall.
    var level: Float { pow(envelope, 1.7) }

    init(low: Float, high: Float) {
        highPass = .highPass(low)
        lowPass = .lowPass(high)
    }

    mutating func push(_ x: Float) {
        let y = lowPass.run(highPass.run(x))
        energy += y * y
    }

    /// Closes a 10 ms hop and returns its loudness in dB.
    mutating func endHop(count: Int) -> Float {
        let db = 10 * log10(energy / Float(count) + 1e-10)
        energy = 0

        recent[cursor] = db
        cursor = (cursor + 1) % recent.count
        hops += 1
        // People often start talking the instant they press the key. Until a second has passed,
        // refuse to mistake that voice for the room.
        let floor = min(max(recent.min() ?? -58, -78), hops < 100 ? -46 : -30)

        // Loud sounds raise the ceiling at once; it drifts back down at 4 dB a second.
        ceiling = max(max(db + 1.5, ceiling - 0.04), floor + 26)

        let gate = floor + 9
        let target = min(max((db - gate) / (ceiling - gate), 0), 1)
        // Rise in about 15 ms, fall in about 60 ms, so syllables separate but nothing flickers.
        envelope += (target - envelope) * (target > envelope ? 0.65 : 0.22)
        if envelope < 0.01 { envelope = 0 }
        return db
    }
}

/// Second-order Butterworth section.
private struct Biquad: Sendable {
    let b0, b1, b2, a1, a2: Float
    var x1: Float = 0
    var x2: Float = 0
    var y1: Float = 0
    var y2: Float = 0

    mutating func run(_ x: Float) -> Float {
        let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1
        x1 = x
        y2 = y1
        y1 = y
        return y
    }

    static func lowPass(_ frequency: Float) -> Biquad { make(frequency, high: false) }
    static func highPass(_ frequency: Float) -> Biquad { make(frequency, high: true) }

    private static func make(_ frequency: Float, high: Bool) -> Biquad {
        let w = 2 * Float.pi * frequency / Float(VoiceMeter.sampleRate)
        let c = cos(w)
        let alpha = sin(w) / (2 * 0.7071)
        let a0 = 1 + alpha
        let edge = high ? (1 + c) / 2 : (1 - c) / 2
        return Biquad(
            b0: edge / a0, b1: (high ? -2 : 2) * edge / a0, b2: edge / a0,
            a1: -2 * c / a0, a2: (1 - alpha) / a0)
    }
}
