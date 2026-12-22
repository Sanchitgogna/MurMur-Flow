import MurMurCore
import SwiftUI

/// The live line: ticks as they arrive, and a smooth clock to draw them by.
@MainActor
final class VoiceLine {
    private(set) var ticks: [VoiceTick] = []
    private(set) var now = VoiceTick.silence
    /// False until the microphone delivers its first samples, which can take a moment on Bluetooth.
    private(set) var isLive = false
    /// How many ticks have passed the caret, including part of one. Moves every frame.
    private(set) var head = 0.0
    private var lastFrame: TimeInterval?
    private var lastSound: TimeInterval = 0

    func reset() {
        ticks = []
        now = .silence
        head = 0
        isLive = false
        lastFrame = nil
        lastSound = Date.timeIntervalSinceReferenceDate
    }

    func add(_ new: [VoiceTick], now: VoiceTick) {
        isLive = true
        ticks += new
        self.now = now
        if now.rise + now.fall > 0.08 { lastSound = Date.timeIntervalSinceReferenceDate }
    }

    /// Moves the line on to this frame. Audio arrives in lumps; the line must not.
    func advance(to time: TimeInterval) {
        defer { lastFrame = time }
        guard let lastFrame, time > lastFrame else { return }
        let behind = Double(ticks.count) - head
        let rate = (1 + min(max((behind - 1) * 0.3, -1), 3)) / VoiceMeter.tickSeconds
        head = min(head + (time - lastFrame) * rate, Double(ticks.count))
    }

    func catchUp() { head = Double(ticks.count) }

    /// A caret blinks when nothing is being typed, and holds still when something is.
    func caretOpacity(at time: TimeInterval) -> Double {
        guard isLive else { return 0.35 }
        let quiet = time - lastSound
        guard quiet > 0.9 else { return 1 }
        return (quiet - 0.9).truncatingRemainder(dividingBy: 1.1) < 0.55 ? 0.15 : 1
    }
}

/// Draws the voice as a line of type.
///
/// The caret sits at the right and the voice trails off to its left, as text does while it is typed.
/// Vowels rise like ascenders, breathy consonants drop like descenders, and pauses leave a word space.
enum LineOfType {
    static let pitch: CGFloat = 4
    static let stroke: CGFloat = 2
    static let rise: CGFloat = 16
    static let fall: CGFloat = 8
    static let caretGap: CGFloat = 6

    static func bar(_ tick: VoiceTick, x: CGFloat, baseline: CGFloat, grown: CGFloat = 1) -> Path {
        let top = baseline - 1 - CGFloat(tick.rise) * rise * grown
        let bottom = baseline + 1 + CGFloat(tick.fall) * fall * grown
        return Path(
            roundedRect: CGRect(x: x - stroke / 2, y: top, width: stroke, height: bottom - top),
            cornerRadius: stroke / 2)
    }

    static func caret(x: CGFloat, baseline: CGFloat) -> Path {
        Path(roundedRect: CGRect(x: x - 1, y: baseline - 15, width: 2, height: 22), cornerRadius: 1)
    }

    /// Silence is a faint dot on the baseline.
    static func strength(_ tick: VoiceTick) -> Double { tick.rise + tick.fall < 0.05 ? 0.28 : 1 }
}

/// The line while listening and thinking.
struct LiveLine: View {
    let line: VoiceLine
    let time: TimeInterval
    /// Set while transcribing: seconds since it began.
    var thinking: TimeInterval?
    let calm: Bool

    var body: some View {
        Canvas { context, size in
            let baseline = size.height / 2 + 4
            let caretX = size.width - 1
            if calm {
                drawCalm(&context, caretX: caretX, baseline: baseline)
                return
            }

            let newest = caretX - LineOfType.caretGap
            let sweep = thinking.map { Self.sweep($0) * newest }
            let last = Int(line.head.rounded(.up)) - 1
            var index = last
            while index >= 0 {
                let age = line.head - Double(index)
                let x = newest - CGFloat(age) * LineOfType.pitch
                if x < 1 { break }
                if index < line.ticks.count {
                    let tick = line.ticks[index]
                    // The far end fades out rather than being cut by the edge of the pill.
                    var opacity = LineOfType.strength(tick) * min(1, Double(x) / 36)
                    if let sweep { opacity *= Self.glow(distance: x - sweep) }
                    context.fill(
                        LineOfType.bar(tick, x: x, baseline: baseline, grown: min(1, CGFloat(age))),
                        with: .color(.primary.opacity(opacity)))
                }
                index -= 1
            }

            if let sweep {
                context.fill(LineOfType.caret(x: sweep, baseline: baseline), with: .color(.accentColor))
            } else {
                // The stroke at the caret follows the voice directly, ahead of the ticks.
                if line.isLive {
                    context.fill(
                        LineOfType.bar(line.now, x: newest, baseline: baseline),
                        with: .color(.primary.opacity(LineOfType.strength(line.now))))
                }
                context.fill(
                    LineOfType.caret(x: caretX, baseline: baseline),
                    with: .color(.accentColor.opacity(line.caretOpacity(at: time))))
            }
        }
    }

    /// The caret reads the line back, left to right, until the words are ready.
    private static func sweep(_ elapsed: TimeInterval) -> CGFloat {
        let t = (elapsed / 0.9).truncatingRemainder(dividingBy: 1)
        return CGFloat(t * t * (3 - 2 * t))
    }

    /// Bright just behind the caret, quiet elsewhere.
    private static func glow(distance: CGFloat) -> Double {
        distance > 0 ? 0.3 : 0.3 + 0.7 * exp(Double(distance) / 26)
    }

    /// Reduce Motion: nothing travels. One stroke beside a still caret shows the level.
    private func drawCalm(_ context: inout GraphicsContext, caretX: CGFloat, baseline: CGFloat) {
        let x = caretX - LineOfType.caretGap
        if thinking == nil {
            context.fill(LineOfType.bar(line.now, x: x, baseline: baseline), with: .color(.primary))
        }
        let opacity = thinking == nil ? (line.isLive ? 1 : 0.35) : 0.35
        context.fill(LineOfType.caret(x: caretX, baseline: baseline), with: .color(.accentColor.opacity(opacity)))
    }
}

/// A finished line used as a progress bar: the caret writes it from left to right.
struct ProgressLine: View {
    let ticks: [VoiceTick]
    let progress: Double

    var body: some View {
        Canvas { context, size in
            let baseline = size.height / 2 + 4
            let count = Int((size.width - 2) / LineOfType.pitch)
            let caretX = 1 + CGFloat(min(max(progress, 0), 1)) * (size.width - 2)
            for index in 0..<count {
                let x = 1 + LineOfType.pitch * (CGFloat(index) + 0.5)
                // The recording opens with a pause; skip to the speech.
                let tick = ticks.isEmpty ? .silence : ticks[(index + 78) % ticks.count]
                let written = x < caretX - 2
                context.fill(
                    LineOfType.bar(written ? tick : .silence, x: x, baseline: baseline),
                    with: .color(.primary.opacity(written ? LineOfType.strength(tick) : 0.2)))
            }
            if progress < 1 {
                context.fill(LineOfType.caret(x: caretX, baseline: baseline), with: .color(.accentColor))
            }
        }
        .frame(height: 40)
        .accessibilityElement()
        .accessibilityLabel("Install progress")
        .accessibilityValue("\(Int(progress * 100)) percent")
    }
}
