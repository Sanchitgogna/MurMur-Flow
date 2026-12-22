import AVFoundation
import AppKit
import MurMurCore
import MurMurKit
import Observation

/// One stretch of speech: the samples, and what the meter made of them.
final class Recording: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var meter = VoiceMeter()
    private var loudest: Float = 0
    let microphone: Microphone

    init(microphone: Microphone) { self.microphone = microphone }

    func add(_ new: [Float]) -> (ticks: [VoiceTick], now: VoiceTick) {
        lock.withLock {
            samples += new
            loudest = max(loudest, new.reduce(0) { max($0, abs($1)) })
            let ticks = meter.process(new)
            return (ticks, meter.now)
        }
    }

    var result: (samples: [Float], speechSeconds: Double, isDeadSilent: Bool) {
        lock.withLock { (samples, meter.speechSeconds, loudest == 0) }
    }
}

/// Runs a dictation from key press to typed words.
@MainActor
@Observable
final class Dictation {
    enum Stage: Equatable {
        case hidden
        case listening(handsFree: Bool)
        case thinking
        case message(String)
    }

    private(set) var stage = Stage.hidden { didSet { stageChanged() } }
    /// The last stage that had something to show. The pill keeps drawing it while it fades out.
    private(set) var shown = Stage.listening(handsFree: false)
    @ObservationIgnored private(set) var shownSince = Date.timeIntervalSinceReferenceDate
    @ObservationIgnored let line = VoiceLine()
    @ObservationIgnored var onStage: (Stage) -> Void = { _ in }
    @ObservationIgnored var needsSetup: () -> Void = {}
    private(set) var last: String?

    @ObservationIgnored private let model: AppModel
    @ObservationIgnored private var gesture = HoldGesture()
    @ObservationIgnored private var recording: Recording?
    @ObservationIgnored private var delivery: Task<Void, Never>?
    @ObservationIgnored private var waiting = 0
    @ObservationIgnored private var dismissal: Task<Void, Never>?
    @ObservationIgnored private lazy var escape = EscapeKey { [weak self] in self?.cancel() }
    @ObservationIgnored private let standIn = ProcessInfo.processInfo.environment["MURMUR_TEST_AUDIO"]
        .map(URL.init(fileURLWithPath:))

    init(model: AppModel) { self.model = model }

    var isListening: Bool { recording != nil }

    // MARK: Input

    func handle(_ event: KeyListener.Event) {
        let now = ProcessInfo.processInfo.systemUptime
        switch event {
        case .down: perform(gesture.keyDown(at: now))
        case .up:
            perform(gesture.keyUp(at: now))
            if case .tapped = gesture.phase {
                Task {
                    try? await Task.sleep(for: .seconds(HoldGesture.secondTapLimit + 0.01))
                    perform(gesture.expire(at: ProcessInfo.processInfo.systemUptime))
                }
            }
        case .otherKey: perform(gesture.otherKey(at: now))
        }
    }

    /// Hands-free start or finish, from the menu or the pill.
    func toggle() {
        let action = gesture.toggle()
        perform(action)
        if action == .start { perform(.lock) }
    }

    func cancel() { perform(gesture.cancel()) }

    private func perform(_ action: HoldGesture.Action?) {
        switch action {
        case .start: start()
        case .lock: if recording != nil { stage = .listening(handsFree: true) }
        case .finish: finish()
        case .cancel: discard()
        case nil: break
        }
    }

    // MARK: Recording

    private func start() {
        guard model.current != nil else {
            _ = gesture.cancel()
            needsSetup()
            return
        }
        guard standIn != nil || AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            _ = gesture.cancel()
            model.allowMicrophone()
            say("MurMur Flow can't hear you yet. Allow the microphone.")
            return
        }

        let recording = Recording(microphone: Microphone(standIn: standIn))
        self.recording = recording
        line.reset()
        stage = .listening(handsFree: false)
        escape.claim()
        if model.preferences.playsSounds { NSSound(named: "Tink")?.play() }

        recording.microphone.start { [weak self] samples in
            let heard = recording.add(samples)
            Task { @MainActor in
                guard let self, self.recording === recording else { return }
                self.line.add(heard.ticks, now: heard.now)
            }
        } failed: { [weak self] error in
            Task { @MainActor in
                guard let self, self.recording === recording else { return }
                _ = self.gesture.cancel()
                self.discard()
                self.say(error.localizedDescription)
            }
        }
    }

    private func discard() {
        guard let recording else { return }
        self.recording = nil
        escape.release()
        stage = waiting > 0 ? .thinking : .hidden
        Task { await recording.microphone.stop() }
    }

    private func finish() {
        guard let recording else { return }
        self.recording = nil
        escape.release()
        stage = .thinking
        if model.preferences.playsSounds { NSSound(named: "Pop")?.play() }

        // Each delivery waits for the one before, so quick successive dictations land in order.
        waiting += 1
        let previous = delivery
        delivery = Task {
            // People let go of the key slightly before the last sound is out.
            try? await Task.sleep(for: .milliseconds(150))
            await recording.microphone.stop()
            await previous?.value
            let message = await deliver(recording)
            waiting -= 1
            guard self.recording == nil, waiting == 0 else { return }
            if let message { say(message) } else { stage = .hidden }
        }
    }

    /// Returns something to tell the person, or nil if the words were simply typed.
    private func deliver(_ recording: Recording) async -> String? {
        let (samples, speechSeconds, isDeadSilent) = recording.result
        if isDeadSilent { return "The microphone is silent. Check Sound settings." }
        // Whisper invents sentences when given silence, so don't ask it.
        if speechSeconds < 0.15 { return "Didn't hear any words" }

        let text: String
        do { text = try await model.transcribe(samples) } catch { return error.localizedDescription }
        guard text.contains(where: { !$0.isWhitespace }) else { return "Didn't hear any words" }

        last = text
        model.remember(text)
        switch await TextInserter.insert(text) {
        case .typed: return nil
        case .copied: return "Copied. Press ⌘V to paste."
        case .passwordField: return "Can't type into a password field"
        }
    }

    private func say(_ message: String) { stage = .message(message) }

    private func stageChanged() {
        if stage != .hidden {
            shown = stage
            shownSince = Date.timeIntervalSinceReferenceDate
        }
        dismissal?.cancel()
        if case .message(let text) = stage {
            dismissal = Task {
                try? await Task.sleep(for: .seconds(1.6 + Double(text.count) * 0.035))
                if !Task.isCancelled { stage = .hidden }
            }
        }
        onStage(stage)
    }

    #if DEBUG
        func show(_ stage: Stage, line ticks: [VoiceTick] = []) {
            line.reset()
            line.add(ticks, now: ticks.last ?? .silence)
            line.catchUp()
            self.stage = stage
        }
    #endif
}
