import AVFoundation
import AppKit
import MurMurCore
import MurMurKit
import Network
import Observation
import ServiceManagement

struct Preferences: Codable, Equatable {
    var languages: [String]
    var model: SpeechModel?
    var key = DictationKey.rightOption
    var removesFillers = true
    var playsSounds = false
    var keepsHistory = true
    var replacements: [Replacement] = []
    /// Seconds of speech transcribed per second, measured on this Mac.
    var speeds: [String: Double] = [:]
    var finishedSetup = false
}

struct Spoken: Codable, Identifiable, Equatable {
    var id = UUID()
    var text: String
    var date: Date
}

struct Installation: Equatable {
    enum Step: Equatable {
        case downloading(bytes: Int64)
        case preparing
        case timing
        case failed(String)
    }
    var model: SpeechModel
    var step: Step
    var started = Date()
    /// Bytes already on disk when this run began, so the time estimate ignores them.
    var resumedAt: Int64?
}

/// Everything the windows show, and the actions behind their buttons.
@MainActor
@Observable
final class AppModel {
    private(set) var mac: HardwareProfile
    var preferences: Preferences {
        didSet {
            guard preferences != oldValue else { return }
            save()
            if preferences.languages != oldValue.languages { languagesChanged() }
        }
    }
    private(set) var history: [Spoken] = []
    private(set) var installation: Installation?
    private(set) var installed: Set<SpeechModel> = []
    private(set) var hearsYou = false
    private(set) var canType = false
    /// Set when the network is a hotspot or in Low Data Mode, where a large download should be asked for.
    private(set) var isMetered = false
    /// The bundled recording, as a voice line. Setup draws its progress with it.
    private(set) var sampleLine: [VoiceTick] = []
    var opensAtLogin: Bool {
        didSet {
            guard opensAtLogin != oldValue else { return }
            do {
                if opensAtLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch { opensAtLogin = SMAppService.mainApp.status == .enabled }
        }
    }

    @ObservationIgnored private let store: ModelStore
    @ObservationIgnored private let isDemo: Bool
    @ObservationIgnored private var installTask: Task<Void, Never>?
    @ObservationIgnored private var engine: (model: SpeechModel, task: Task<any SpeechEngine, Error>)?
    @ObservationIgnored var permissionsChanged: () -> Void = {}

    init() {
        mac = HardwareProbe.read()
        store = .shared
        isDemo = false
        let saved = UserDefaults.standard.data(forKey: "preferences")
            .flatMap { try? JSONDecoder().decode(Preferences.self, from: $0) }
        preferences = saved ?? Preferences(languages: Languages.codes(from: Locale.preferredLanguages))
        opensAtLogin = SMAppService.mainApp.status == .enabled
        history = Self.loadHistory()
        refreshInstalled()
        refreshPermissions()
        loadSampleLine()
        if let model = preferences.model, installed.contains(model) { _ = loadEngine(model) }
    }

    // MARK: Recommendation

    var recommendation: Recommendation {
        Recommender.recommend(for: mac, languages: preferences.languages)
    }

    /// The model in use: installed, chosen and still present.
    var current: SpeechModel? {
        preferences.model.flatMap { installed.contains($0) ? $0 : nil }
    }

    var isReady: Bool { current != nil && hearsYou && canType }

    /// A lighter model worth offering because this one measured slow here.
    var quickerModel: SpeechModel? {
        guard let current, let speed = preferences.speeds[current.id] else { return nil }
        return Recommender.quickerModel(than: current, measuredSpeed: speed, on: mac, languages: preferences.languages)
    }

    private func languagesChanged() {
        // Mid-setup, a new language can change which model is right. Switch before more is downloaded.
        guard !preferences.finishedSetup, let installation, installation.model != recommendation.model else { return }
        install(recommendation.model)
    }

    // MARK: Installing

    /// Starts the recommended install without being asked, unless that could cost money or fill the disk.
    func beginSetup() async {
        guard current == nil, installation == nil else { return }
        let pick = recommendation
        guard pick.fitsOnDisk else { return }
        if !installed.contains(pick.model), await Self.networkIsMetered() {
            isMetered = true
            return
        }
        install(pick.model)
    }

    /// Downloads if needed, loads, times on this Mac, then switches to it.
    func install(_ model: SpeechModel) {
        guard !isDemo else { return }
        let previous = installTask
        previous?.cancel()
        isMetered = false
        installation = Installation(model: model, step: .downloading(bytes: 0))
        installTask = Task {
            // Let the cancelled download close its files before a new one opens them.
            await previous?.value
            do {
                try await store.install(model) { bytes in
                    Task { @MainActor in self.downloaded(bytes, of: model) }
                }
                try Task.checkCancellation()
                refreshInstalled()
                step(.preparing, for: model)
                let engine = try await loadEngine(model).value
                try Task.checkCancellation()
                step(.timing, for: model)
                let speed = await Self.time(engine)
                try Task.checkCancellation()
                if let speed { preferences.speeds[model.id] = speed }
                preferences.model = model
                installation = nil
            } catch is CancellationError {
                if installation?.model == model { installation = nil }
            } catch {
                if self.engine?.model == model { self.engine = nil }
                step(.failed(error.localizedDescription), for: model)
            }
            mac = HardwareProbe.read()  // free disk space has moved
        }
    }

    func stopInstalling() {
        installTask?.cancel()
        installation = nil
        // The model that was in use before is still the choice; put it back in memory.
        if let current { _ = loadEngine(current) }
    }

    func use(_ model: SpeechModel) {
        guard installed.contains(model) else { return install(model) }
        if preferences.speeds[model.id] == nil { return install(model) }
        _ = loadEngine(model)
        preferences.model = model
    }

    func remove(_ model: SpeechModel) {
        guard !isDemo else { return }
        if engine?.model == model { engine = nil }
        if preferences.model == model { preferences.model = nil }
        preferences.speeds[model.id] = nil
        try? store.remove(model)
        refreshInstalled()
        mac = HardwareProbe.read()
        if preferences.model == nil, let other = SpeechModel.allCases.first(where: installed.contains) { use(other) }
    }

    private func downloaded(_ bytes: Int64, of model: SpeechModel) {
        guard var current = installation, current.model == model, case .downloading = current.step else { return }
        if current.resumedAt == nil {
            current.resumedAt = bytes
            current.started = Date()
        }
        current.step = .downloading(bytes: bytes)
        installation = current
    }

    private func step(_ step: Installation.Step, for model: SpeechModel) {
        guard installation?.model == model else { return }
        installation?.step = step
    }

    private func refreshInstalled() {
        installed = Set(SpeechModel.allCases.filter(store.isInstalled))
    }

    private static func networkIsMetered() async -> Bool {
        let monitor = NWPathMonitor()
        defer { monitor.cancel() }
        for await path in monitor { return path.isExpensive || path.isConstrained }
        return false
    }

    // MARK: Transcribing

    @discardableResult
    private func loadEngine(_ model: SpeechModel) -> Task<any SpeechEngine, Error> {
        if let engine, engine.model == model { return engine.task }
        let folder = store.folder(for: model)
        let mac = mac
        let task = Task { try await SpeechEngines.load(model, from: folder, on: mac) }
        engine = (model, task)
        return task
    }

    func transcribe(_ samples: [Float]) async throws -> String {
        guard let current else { throw EngineError.failed }
        let task = loadEngine(current)
        let engine: any SpeechEngine
        do { engine = try await task.value } catch {
            self.engine = nil
            throw EngineError.cannotLoad(current)
        }
        let languages = preferences.languages.filter(current.languages.contains)
        let raw = try await engine.transcribe(
            samples, languages: languages, vocabulary: preferences.replacements.map(\.write).filter { !$0.isEmpty })
        let language = raw.language ?? LanguageGuess.of(raw.text, among: languages)
        return TextCleaner(removesFillers: preferences.removesFillers, replacements: preferences.replacements)
            .clean(raw.text, language: language)
    }

    /// Runs the bundled recording twice. The first run warms the model up; the second is the real speed.
    private static func time(_ engine: any SpeechEngine) async -> Double? {
        guard let url = sampleURL, let samples = try? AudioFile.samples(from: url) else { return nil }
        var speed: Double?
        for _ in 0..<2 {
            let start = ContinuousClock.now
            guard let result = try? await engine.transcribe(samples, languages: ["en"], vocabulary: []),
                !result.text.isEmpty
            else { return nil }
            let taken = (ContinuousClock.now - start) / .seconds(1)
            speed = Double(samples.count) / Double(VoiceMeter.sampleRate) / max(taken, 0.001)
        }
        return speed
    }

    static var sampleURL: URL? { Bundle.main.url(forResource: "sample", withExtension: "wav") }

    private func loadSampleLine() {
        guard let url = Self.sampleURL, let samples = try? AudioFile.samples(from: url) else { return }
        var meter = VoiceMeter()
        sampleLine = meter.process(samples)
    }

    // MARK: Permissions

    func refreshPermissions() {
        guard !isDemo else { return }
        let hears = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let types = AXIsProcessTrusted()
        guard hears != hearsYou || types != canType else { return }
        hearsYou = hears
        canType = types
        permissionsChanged()
    }

    func allowMicrophone() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            Task {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
                refreshPermissions()
            }
        } else {
            openPrivacySettings("Privacy_Microphone")
        }
    }

    func allowTyping() {
        // Adds the app to the list in System Settings, so there is only a switch to turn on.
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        if !AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary) {
            openPrivacySettings("Privacy_Accessibility")
        }
    }

    private func openPrivacySettings(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }

    // MARK: History

    func remember(_ text: String) {
        guard preferences.keepsHistory else { return }
        history.insert(Spoken(text: text, date: Date()), at: 0)
        history = Array(history.prefix(200))
        saveHistory()
    }

    func forget(_ item: Spoken) {
        history.removeAll { $0.id == item.id }
        saveHistory()
    }

    func forgetEverything() {
        history = []
        saveHistory()
    }

    private static let historyFile = AppFolder.url.appendingPathComponent("history.json")

    private static func loadHistory() -> [Spoken] {
        (try? Data(contentsOf: historyFile)).flatMap { try? JSONDecoder().decode([Spoken].self, from: $0) } ?? []
    }

    private func saveHistory() {
        guard !isDemo else { return }
        try? FileManager.default.createDirectory(at: AppFolder.url, withIntermediateDirectories: true)
        try? JSONEncoder().encode(history).write(to: Self.historyFile, options: .atomic)
    }

    private func save() {
        guard !isDemo else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(preferences), forKey: "preferences")
    }

    #if DEBUG
        /// Fixed state for screenshots. Never touches the disk, the network or real settings.
        init(
            demo mac: HardwareProfile, preferences: Preferences, installed: Set<SpeechModel>,
            installation: Installation? = nil, permissions: (hears: Bool, types: Bool), history: [Spoken] = []
        ) {
            self.mac = mac
            self.preferences = preferences
            store = ModelStore(root: FileManager.default.temporaryDirectory)
            isDemo = true
            opensAtLogin = false
            self.installed = installed
            self.installation = installation
            hearsYou = permissions.hears
            canType = permissions.types
            self.history = history
            loadSampleLine()
        }
    #endif
}
