import AppKit
import MurMurKit
import SwiftUI

@main
enum MurMurFlow {
    @MainActor static func main() {
        let app = NSApplication.shared
        #if DEBUG
            if let flag = CommandLine.arguments.firstIndex(of: "--screenshots") {
                let folder = CommandLine.arguments[flag + 1]
                let delegate = ScreenshotDelegate(folder: URL(fileURLWithPath: folder))
                app.delegate = delegate
                app.setActivationPolicy(.regular)
                withExtendedLifetime(delegate) { app.run() }
                return
            }
        #endif
        let delegate = AppDelegate()
        app.delegate = delegate
        // Lives in the menu bar. It joins the Dock only while a window is open.
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let model = AppModel()
    private lazy var dictation = Dictation(model: model)
    private lazy var pill = PillPanel(dictation: dictation)
    private lazy var keys = KeyListener(key: model.preferences.key) { [weak self] in self?.dictation.handle($0) }
    private var status: NSStatusItem?
    private var window: NSWindow?
    private var permissionTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = Self.menuBar()
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = Self.glyph()
        status.button?.setAccessibilityLabel("MurMur Flow")
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
        self.status = status

        dictation.onStage = { [weak self] in self?.pill.follow($0) }
        dictation.needsSetup = { [weak self] in self?.open(setup: true) }
        keys.listen()
        model.permissionsChanged = { [weak self] in self?.keys.listen() }
        // macOS sends no notice when a permission is switched on in System Settings.
        permissionTimer = .scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.model.refreshPermissions()
                self.keys.key = self.model.preferences.key
            }
        }
        permissionTimer?.tolerance = 0.5

        if !model.preferences.finishedSetup || model.current == nil { open(setup: true) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        open(setup: !model.preferences.finishedSetup)
        return false
    }

    // MARK: Windows

    private func open(setup: Bool, page: Page = .history) {
        window?.delegate = nil
        window?.close()

        let content: NSView
        if setup {
            content = NSHostingView(rootView: SetupView(model: model) { [weak self] in
                self?.model.preferences.finishedSetup = true
                self?.window?.close()
            })
        } else {
            content = NSHostingView(rootView: MainView(model: model, page: page))
        }
        let window = Self.window(content: content, resizable: !setup)
        window.delegate = self
        self.window = window
        NSApp.setActivationPolicy(.regular)
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    static func window(content: NSView, resizable: Bool) -> NSWindow {
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        if resizable { style.insert(.resizable) }
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: content.fittingSize), styleMask: style, backing: .buffered,
            defer: false)
        window.title = "MurMur Flow"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.contentView = content
        if resizable { window.setContentSize(NSSize(width: 640, height: 540)) }
        return window
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        NSApp.setActivationPolicy(.accessory)
    }

    // MARK: Menus

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        add(to: menu, dictation.isListening ? "Finish Dictating" : "Start Dictating", #selector(toggleDictation))
        if dictation.last != nil { add(to: menu, "Copy Last Dictation", #selector(copyLast)) }
        menu.addItem(.separator())
        if model.preferences.finishedSetup, model.current != nil {
            add(to: menu, "History", #selector(openHistory))
            add(to: menu, "Models", #selector(openModels))
            add(to: menu, "Settings", #selector(openSettings))
        } else {
            add(to: menu, "Finish Setup", #selector(openSetup))
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit MurMur Flow", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    private func add(to menu: NSMenu, _ title: String, _ action: Selector) {
        menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
    }

    @objc private func toggleDictation() { dictation.toggle() }
    @objc private func copyLast() { dictation.last.map(TextInserter.copy) }
    @objc private func openHistory() { open(setup: false) }
    @objc private func openModels() { open(setup: false, page: .models) }
    @objc private func openSettings() { open(setup: false, page: .settings) }
    @objc private func openSetup() { open(setup: true) }

    /// Needed even though the app has no menu bar of its own: without an Edit menu, ⌘C and ⌘V do nothing.
    private static func menuBar() -> NSMenu {
        let bar = NSMenu()
        func menu(_ title: String, _ items: [(String, Selector, String)]) {
            let submenu = NSMenu(title: title)
            for (name, action, key) in items { submenu.addItem(withTitle: name, action: action, keyEquivalent: key) }
            let item = NSMenuItem()
            item.submenu = submenu
            bar.addItem(item)
        }
        menu("MurMur Flow", [
            ("Hide MurMur Flow", #selector(NSApplication.hide(_:)), "h"),
            ("Quit MurMur Flow", #selector(NSApplication.terminate(_:)), "q"),
        ])
        menu("Edit", [
            ("Undo", Selector(("undo:")), "z"),
            ("Cut", #selector(NSText.cut(_:)), "x"),
            ("Copy", #selector(NSText.copy(_:)), "c"),
            ("Paste", #selector(NSText.paste(_:)), "v"),
            ("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        menu("Window", [
            ("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            ("Close", #selector(NSWindow.performClose(_:)), "w"),
        ])
        return bar
    }

    /// The line of type and its caret, at menu bar size.
    private static func glyph() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            NSColor.black.setFill()
            // x, how far it rises, how far it falls
            for (x, rise, fall) in [(1.5, 3.0, 1.0), (4.5, 6.5, 1.0), (7.5, 4.0, 3.5), (10.5, 5.5, 1.0)] {
                NSBezierPath(
                    roundedRect: NSRect(x: x, y: 11 - rise, width: 1.5, height: rise + fall), xRadius: 0.75, yRadius: 0.75
                ).fill()
            }
            NSBezierPath(rect: NSRect(x: 14.5, y: 2.5, width: 1.5, height: 13)).fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}
