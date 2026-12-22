import AppKit
import Carbon.HIToolbox

/// The keys that can be held to talk. All sit under a thumb and do nothing when pressed alone.
public enum DictationKey: String, CaseIterable, Codable, Sendable, Identifiable {
    case rightOption, rightCommand, function

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .rightOption: "Right Option"
        case .rightCommand: "Right Command"
        case .function: "Globe (fn)"
        }
    }

    /// How the key reads in a sentence: "Hold right ⌥ and talk."
    public var symbol: String {
        switch self {
        case .rightOption: "right ⌥"
        case .rightCommand: "right ⌘"
        case .function: "fn"
        }
    }

    public var keyCode: CGKeyCode {
        switch self {
        case .rightOption: CGKeyCode(kVK_RightOption)
        case .rightCommand: CGKeyCode(kVK_RightCommand)
        case .function: CGKeyCode(kVK_Function)
        }
    }

    /// The bit that is set while this exact key is down. The left and right keys have separate ones.
    var mask: UInt {
        switch self {
        case .rightOption: 0x40
        case .rightCommand: 0x10
        case .function: NSEvent.ModifierFlags.function.rawValue
        }
    }

    /// macOS opens emoji or switches keyboard on a Globe press unless told not to.
    public static var globeKeyIsBusy: Bool {
        let setting = CFPreferencesCopyAppValue("AppleFnUsageType" as CFString, "com.apple.HIToolbox" as CFString)
        return (setting as? NSNumber)?.intValue != 0
    }
}

/// Watches the dictation key everywhere. It only observes, so it can never delay or swallow typing.
@MainActor
public final class KeyListener {
    public enum Event: Sendable { case down, up, otherKey }

    public var key: DictationKey
    private let handle: (Event) -> Void
    private var monitors: [Any] = []
    private var isDown = false

    public init(key: DictationKey, handle: @escaping (Event) -> Void) {
        self.key = key
        self.handle = handle
    }

    /// Call again after Accessibility is granted: monitors added before that stay silent.
    public func listen() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown]
        if let everywhere = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] in self?.see($0) }) {
            monitors.append(everywhere)
        }
        // Global monitors skip this app's own windows.
        if let here = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] in self?.see($0); return $0 }) {
            monitors.append(here)
        }
    }

    private func see(_ event: NSEvent) {
        if event.type == .keyDown {
            handle(.otherKey)
            return
        }
        guard event.keyCode == key.keyCode else {
            // Another modifier while the key is down means a shortcut is being typed.
            if isDown { handle(.otherKey) }
            return
        }
        let down = event.modifierFlags.rawValue & key.mask != 0
        guard down != isDown else { return }
        isDown = down
        handle(down ? .down : .up)
    }
}

/// Claims Escape while dictating, so it cancels without also closing something in the app behind.
@MainActor
public final class EscapeKey {
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void

    public init(action: @escaping () -> Void) { self.action = action }

    public func claim() {
        guard hotKey == nil else { return }
        if handler == nil {
            var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(
                GetApplicationEventTarget(),
                { _, _, context in
                    let key = Unmanaged<EscapeKey>.fromOpaque(context!).takeUnretainedValue()
                    MainActor.assumeIsolated { key.action() }
                    return noErr
                }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), &handler)
        }
        let id = EventHotKeyID(signature: 0x4D55_524D, id: 1)  // "MURM"
        RegisterEventHotKey(UInt32(kVK_Escape), 0, id, GetApplicationEventTarget(), 0, &hotKey)
    }

    public func release() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
    }
}
