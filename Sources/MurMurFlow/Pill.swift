import AppKit
import SwiftUI

/// The small floating line near the bottom of the screen. It exists only while there is something to show.
struct PillView: View {
    let dictation: Dictation
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var calm

    static let height: CGFloat = 40
    private static let inset: CGFloat = 19
    private static let longest: CGFloat = 158

    var body: some View {
        TimelineView(.animation(paused: dictation.stage == .hidden)) { frame in
            let time = frame.date.timeIntervalSinceReferenceDate
            content(at: time)
                .frame(height: Self.height)
                .background(ground)
                .scaleEffect(dictation.stage == .hidden ? 0.9 : 1)
                .opacity(dictation.stage == .hidden ? 0 : 1)
                .animation(.easeOut(duration: 0.16), value: dictation.stage == .hidden)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func content(at time: TimeInterval) -> some View {
        switch dictation.stage {
        case .message(let text):
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 18)
        case .hidden, .thinking:
            line(at: time, thinking: time - dictation.stageStarted)
        case .listening(let handsFree):
            HStack(spacing: 0) {
                line(at: time, thinking: nil, trailing: handsFree ? 10 : Self.inset)
                if handsFree { stop.padding(.trailing, 7) }
            }
        }
    }

    private func line(at time: TimeInterval, thinking: TimeInterval?, trailing: CGFloat = inset) -> some View {
        dictation.line.advance(to: time)
        // The pill grows with the first words, then holds and lets them scroll.
        let written = CGFloat(dictation.line.head) * LineOfType.pitch + LineOfType.caretGap + 2
        let width = calm ? LineOfType.caretGap + 3 : min(max(written, LineOfType.caretGap + 3), Self.longest)
        return LiveLine(line: dictation.line, time: time, thinking: thinking, calm: calm)
            .frame(width: width)
            .padding(.leading, Self.inset)
            .padding(.trailing, trailing)
            .accessibilityElement()
            .accessibilityLabel(thinking == nil ? "Listening" : "Writing")
    }

    private var stop: some View {
        Button(action: dictation.toggle) {
            RoundedRectangle(cornerRadius: 2)
                .fill(.primary)
                .frame(width: 8, height: 8)
                .frame(width: 26, height: 26)
                .background(.primary.opacity(0.1), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Finish dictating")
    }

    private var ground: some View {
        Capsule()
            .fill(scheme == .dark ? Color.black : Color.white)
            .overlay(Capsule().strokeBorder(.primary.opacity(scheme == .dark ? 0.18 : 0.08), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.22), radius: 12, y: 4)
    }
}

final class PillPanel: NSPanel {
    private static let size = NSSize(width: 460, height: 96)

    init(dictation: Dictation) {
        super.init(
            contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        contentView = NSHostingView(rootView: PillView(dictation: dictation))
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func follow(_ stage: Dictation.Stage) {
        // Clicks pass straight through, except when there is a stop button to press.
        ignoresMouseEvents = stage != .listening(handsFree: true)
        if stage == .hidden {
            Task {
                try? await Task.sleep(for: .milliseconds(220))
                if (self.contentView as? NSHostingView<PillView>)?.rootView.dictation.stage == .hidden { self.orderOut(nil) }
            }
            return
        }
        if !isVisible { place() }
        orderFrontRegardless()
    }

    private func place() {
        // The screen being worked on, just above the Dock.
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let area = screen.visibleFrame
        setFrameOrigin(NSPoint(x: area.midX - Self.size.width / 2, y: area.minY - 12))
    }
}
