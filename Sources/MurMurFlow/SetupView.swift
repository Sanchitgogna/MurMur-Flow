import MurMurCore
import MurMurKit
import SwiftUI

/// First launch, on one page: the model installs itself at the top while permissions are granted below.
struct SetupView: View {
    @Bindable var model: AppModel
    let done: () -> Void
    @State private var trial = ""
    @FocusState private var isTrying: Bool

    /// What is being installed, or already was, or should be.
    private var pick: SpeechModel {
        model.installation?.model ?? model.current ?? model.recommendation.model
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            machine
            headline.padding(.top, 20)
            progress.padding(.top, 18)

            VStack(spacing: 16) {
                Divider()
                permission(
                    "Microphone", "To hear you. It is only on while you dictate.", isOn: model.hearsYou,
                    action: model.allowMicrophone)
                permission(
                    "Accessibility", "To notice the key you hold, and to type where your cursor is.",
                    isOn: model.canType, action: model.allowTyping)
                Divider()
            }
            .padding(.top, 24)

            trialField.padding(.top, 24)
        }
        .padding(.horizontal, 44)
        .padding(.top, 44)
        .padding(.bottom, 32)
        .frame(width: 580)
        .background(Theme.ground)
        .task { await model.beginSetup() }
        .onChange(of: model.isReady) { _, ready in if ready { isTrying = true } }
    }

    private var machine: some View {
        HStack(spacing: 14) {
            // macOS supplies a picture of this very model.
            Image(nsImage: NSImage(named: NSImage.computerName) ?? NSImage())
                .resizable()
                .scaledToFit()
                .frame(width: 60, height: 60)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.mac.family).font(Theme.body.weight(.medium))
                Text("\(model.mac.isAppleSilicon ? "Apple \(model.mac.shortChip)" : model.mac.shortChip), \(model.mac.memoryGB) GB memory")
                    .font(Theme.body)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            LanguagePicker(codes: $model.preferences.languages)
        }
    }

    private var headline: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(pick == model.recommendation.model ? "\(pick.name) suits this Mac best" : pick.name)
                .font(Theme.title)
            Text(pick == model.recommendation.model ? model.recommendation.reason : pick.blurb)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: 8) {
            ProgressLine(ticks: model.sampleLine, progress: fraction)
            HStack(alignment: .firstTextBaseline) {
                Text(InstallStatus.text(model, pick: pick))
                    .font(Theme.body.monospacedDigit())
                    .foregroundStyle(isFailed ? .primary : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 16)
                if isFailed {
                    Button("Try again") { model.install(pick) }
                } else if model.installation == nil, model.current == nil, model.recommendation.fitsOnDisk {
                    Button("Install") { model.install(pick) }
                } else {
                    alternatives
                }
            }
            .frame(minHeight: 22)
        }
    }

    private var alternatives: some View {
        Menu("Choose another") {
            ForEach(SpeechModel.allCases.filter { $0 != pick && $0.runs(on: model.mac) }) { other in
                Button("\(other.name), \(Recommender.size(other))") { model.use(other) }
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .foregroundStyle(.secondary)
    }

    private var isFailed: Bool {
        if case .failed = model.installation?.step { true } else { false }
    }

    private var fraction: Double {
        switch model.installation?.step {
        case .downloading(let bytes): 0.96 * Double(bytes) / Double(pick.source.totalBytes)
        case .preparing: 0.97
        case .timing: 0.99
        case .failed: 0
        case nil: model.current == nil ? 0 : 1
        }
    }

    private func permission(_ title: String, _ detail: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Row(title: title, detail: detail) {
            if isOn { Granted() } else { Button("Allow", action: action) }
        }
    }

    private var trialField: some View {
        VStack(alignment: .leading, spacing: 20) {
            TextField(
                "", text: $trial, prompt: Text(invitation).foregroundStyle(.tertiary), axis: .vertical
            )
            .textFieldStyle(.plain)
            .font(Theme.spoken(20))
            .lineLimit(2...4)
            .lineSpacing(4)
            .focused($isTrying)
            .disabled(!model.isReady)
            .accessibilityLabel("Try dictating here")

            HStack {
                Text("Nothing you say leaves this Mac.")
                    .font(Theme.body)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done", action: done)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.isReady)
            }
        }
    }

    private var invitation: String {
        if model.isReady { return "Hold \(model.preferences.key.symbol) and say something" }
        if model.current == nil { return "Try it here once the model is in" }
        return "Allow both above, then try it here"
    }
}

enum InstallStatus {
    @MainActor static func text(_ model: AppModel, pick: SpeechModel) -> String {
        guard let installation = model.installation, installation.model == pick else {
            if model.current == pick { return ready(model, pick) }
            if !model.recommendation.fitsOnDisk { return "Not enough free space" }
            if model.isMetered { return "\(Recommender.size(pick)). Waiting for your go-ahead, because this network may charge for data." }
            return Recommender.size(pick)
        }
        switch installation.step {
        case .downloading(let bytes):
            let text = "Installing, \(Recommender.size(bytes: bytes)) of \(Recommender.size(pick))"
            return remaining(installation, bytes: bytes, total: pick.source.totalBytes).map { "\(text), \($0)" } ?? text
        case .preparing: return "Fitting it to this Mac. The first time can take a minute."
        case .timing: return "Timing it on this Mac"
        case .failed(let reason): return reason
        }
    }

    @MainActor private static func ready(_ model: AppModel, _ pick: SpeechModel) -> String {
        guard let speed = model.preferences.speeds[pick.id] else { return "Installed" }
        return "Installed. On this Mac it writes down 10 seconds of speech in \(seconds(10 / speed))."
    }

    static func seconds(_ value: Double) -> String {
        if value < 0.1 { return "under 0.1 seconds" }
        return "\((value * 10).rounded() / 10) seconds"
    }

    private static func remaining(_ installation: Installation, bytes: Int64, total: Int64) -> String? {
        let elapsed = Date().timeIntervalSince(installation.started)
        guard let start = installation.resumedAt, elapsed > 3, bytes > start else { return nil }
        let left = Double(total - bytes) / (Double(bytes - start) / elapsed)
        if left < 60 { return "less than a minute left" }
        let minutes = Int((left / 60).rounded(.up))
        return "about \(minutes) minutes left"
    }
}
