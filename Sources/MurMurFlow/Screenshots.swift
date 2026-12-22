#if DEBUG
    import AppKit
    import MurMurCore
    import MurMurKit
    import SwiftUI

    /// Shows each screen with fixed content and photographs it. Used to review the design on CI.
    @MainActor
    final class ScreenshotDelegate: NSObject, NSApplicationDelegate {
        private let folder: URL

        init(folder: URL) { self.folder = folder }

        func applicationDidFinishLaunching(_ notification: Notification) {
            Task {
                do { try await run() } catch { print("screenshots failed: \(error)") }
                NSApp.terminate(nil)
            }
        }

        private let air = HardwareProfile(
            modelName: "MacBook Air (13-inch, M2, 2022)", chip: "Apple M2", isAppleSilicon: true,
            memoryBytes: 16 << 30, performanceCores: 4, gpuCores: 8, freeDiskBytes: 120_000_000_000, systemVersion: "26.2")

        private let said = [
            "Can we move the review to Thursday? I'd like Priya to see the new numbers before we decide.",
            "The waveform shouldn't bounce. It should read like a sentence being written.",
            "Milk, coriander, two lemons, and the good olive oil.",
        ]

        private func run() async throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                NSApp.appearance = NSAppearance(named: appearance)
                let mode = appearance == .aqua ? "light" : "dark"
                try await windows(mode)
                try await pills(mode)
            }
        }

        private func windows(_ mode: String) async throws {
            let total = SpeechModel.parakeetUltra.source.totalBytes
            var fresh = Preferences(languages: ["en"])
            let installing = AppModel(
                demo: air, preferences: fresh, installed: [],
                installation: Installation(
                    model: .parakeetUltra, step: .downloading(bytes: total * 42 / 100),
                    started: Date().addingTimeInterval(-60), resumedAt: 0),
                permissions: (true, false))
            try await shoot(SetupView(model: installing) {}, "setup-installing-\(mode)")

            fresh.languages = ["en", "hi"]
            fresh.model = .whisperTurbo
            fresh.speeds = [SpeechModel.whisperTurbo.id: 11.4]
            let ready = AppModel(demo: air, preferences: fresh, installed: [.whisperTurbo], permissions: (true, true))
            try await shoot(SetupView(model: ready) {}, "setup-ready-\(mode)")

            fresh.languages = ["en"]
            let failed = AppModel(
                demo: air, preferences: Preferences(languages: ["en"]), installed: [],
                installation: Installation(model: .parakeetUltra, step: .failed(InstallError.offline.localizedDescription)),
                permissions: (false, false))
            try await shoot(SetupView(model: failed) {}, "setup-failed-\(mode)")

            var settled = Preferences(languages: ["en"], model: .parakeetUltra)
            settled.speeds = [SpeechModel.parakeetUltra.id: 96, SpeechModel.whisperSmall.id: 21]
            settled.replacements = [Replacement(heard: "mur mur", write: "MurMur"), Replacement(heard: "prya", write: "Priya")]
            let history = said.enumerated().map {
                Spoken(text: $1, date: Date().addingTimeInterval(Double($0) * -4_000 - 130))
            }
            let used = AppModel(
                demo: air, preferences: settled, installed: [.parakeetUltra, .whisperSmall], permissions: (true, true),
                history: history)
            for page in Page.allCases {
                try await shoot(MainView(model: used, page: page), "\(page.rawValue.lowercased())-\(mode)", resizable: true)
            }
            let empty = AppModel(
                demo: air, preferences: settled, installed: [.parakeetUltra], permissions: (true, true))
            try await shoot(MainView(model: empty), "history-empty-\(mode)", resizable: true)
        }

        private func shoot(_ view: some View, _ name: String, resizable: Bool = false) async throws {
            let window = AppDelegate.window(content: NSHostingView(rootView: view), resizable: resizable)
            window.center()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            try await Task.sleep(for: .milliseconds(500))
            try capture(["-l\(window.windowNumber)"], name)
            window.close()
        }

        /// Every pill state in one picture, over a plain page.
        private func pills(_ mode: String) async throws {
            let model = AppModel(
                demo: air, preferences: Preferences(languages: ["en"]), installed: [], permissions: (true, true))
            let ticks = model.sampleLine
            let states: [(Dictation.Stage, [VoiceTick])] = [
                (.listening(handsFree: false), Array(ticks.prefix(82).suffix(1))),
                (.listening(handsFree: false), Array(ticks.prefix(96).suffix(18))),
                (.listening(handsFree: false), Array(ticks.prefix(134))),
                (.listening(handsFree: true), Array(ticks.prefix(206))),
                (.thinking, Array(ticks.prefix(206))),
                (.message("Didn't hear any words"), []),
                (.message("Copied. Press ⌘V to paste."), []),
            ]
            let dictations = states.map { stage, line in
                let dictation = Dictation(model: model)
                dictation.show(stage, line: line)
                return dictation
            }
            let sheet = VStack(spacing: 0) {
                ForEach(dictations.indices, id: \.self) { PillView(dictation: dictations[$0]).frame(height: 72) }
            }
            .padding(.vertical, 24)
            .frame(width: 420)
            .background(Color(nsColor: .windowBackgroundColor))
            try await shoot(sheet, "pill-\(mode)")
        }

        private func capture(_ arguments: [String], _ name: String) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-x", "-o"] + arguments + [folder.appendingPathComponent(name + ".png").path]
            try process.run()
            process.waitUntilExit()
        }
    }
#endif
