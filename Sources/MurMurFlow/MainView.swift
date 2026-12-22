import MurMurCore
import MurMurKit
import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case history = "History"
    case models = "Models"
    case dictionary = "Dictionary"
    case settings = "Settings"
    var id: String { rawValue }
}

struct MainView: View {
    @Bindable var model: AppModel
    @State var page = Page.history

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            tabs
            Group {
                switch page {
                case .history: HistoryPage(model: model)
                case .models: ModelsPage(model: model)
                case .dictionary: DictionaryPage(model: model)
                case .settings: SettingsPage(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minWidth: 560, idealWidth: 640, minHeight: 440, idealHeight: 540)
        .background(Theme.ground)
    }

    private var tabs: some View {
        HStack(spacing: 22) {
            ForEach(Page.allCases) { item in
                Button { page = item } label: {
                    Text(item.rawValue)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(page == item ? .primary : .tertiary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(page == item ? .isSelected : [])
            }
        }
        .padding(.horizontal, 32)
        .padding(.top, 40)
        .padding(.bottom, 20)
    }
}

private struct HistoryPage: View {
    let model: AppModel

    var body: some View {
        if model.history.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(model.preferences.keepsHistory ? "Hold \(model.preferences.key.symbol) anywhere and talk." : "History is off.")
                    .font(Theme.spoken(20))
                Text(
                    model.preferences.keepsHistory
                        ? "What you say is typed where your cursor is, and kept here on this Mac."
                        : "Turn it on in Settings to keep what you dictate on this Mac."
                )
                .font(Theme.body)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 32)
            .padding(.top, 8)
        } else {
            VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(model.history) { HistoryRow(item: $0, forget: model.forget) }
                    }
                    .padding(.horizontal, 32)
                }
                HStack {
                    Text("Kept on this Mac only")
                    Spacer()
                    Button("Clear history", action: model.forgetEverything)
                }
                .font(Theme.body)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 32)
                .padding(.vertical, 14)
            }
        }
    }
}

private struct HistoryRow: View {
    let item: Spoken
    let forget: (Spoken) -> Void
    @State private var isHovered = false
    @State private var isCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.text)
                .font(Theme.spoken(16))
                .lineSpacing(4)
                .textSelection(.enabled)
                .frame(maxWidth: 520, alignment: .leading)
            HStack(spacing: 14) {
                Text(item.date, format: .relative(presentation: .named))
                    .foregroundStyle(.secondary)
                Button(isCopied ? "Copied" : "Copy") {
                    TextInserter.copy(item.text)
                    isCopied = true
                }
                .opacity(isHovered ? 1 : 0)
                Button("Delete") { forget(item) }
                    .opacity(isHovered ? 1 : 0)
            }
            .font(.system(size: 12))
            .buttonStyle(.link)
        }
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onHover {
            isHovered = $0
            if !$0 { isCopied = false }
        }
        .contextMenu {
            Button("Copy") { TextInserter.copy(item.text) }
            Button("Delete") { forget(item) }
        }
    }
}

private struct ModelsPage: View {
    let model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(advice)
                    .font(Theme.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 500, alignment: .leading)
                    .padding(.bottom, 12)
                ForEach(SpeechModel.allCases) { item in
                    Divider()
                    ModelRow(model: model, item: item).padding(.vertical, 14)
                }
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 24)
        }
    }

    private var advice: String {
        if let quicker = model.quickerModel, let current = model.current {
            return "\(current.name) is slow on this Mac. \(quicker.name) would keep up better."
        }
        let pick = model.recommendation
        return "\(model.mac.summary). \(pick.model.name) suits it best. \(pick.reason)"
    }
}

private struct ModelRow: View {
    let model: AppModel
    let item: SpeechModel

    private var step: Installation.Step? {
        model.installation?.model == item ? model.installation?.step : nil
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(item.name).font(Theme.body.weight(.medium))
                    if model.recommendation.model == item {
                        Text("Recommended").font(Theme.body).foregroundStyle(Color.accentColor)
                    }
                }
                Text(item.blurb).font(Theme.body).foregroundStyle(.secondary)
                Text(facts).font(Theme.body.monospacedDigit()).foregroundStyle(.secondary)
                if step != nil {
                    Text(InstallStatus.text(model, pick: item))
                        .font(Theme.body.monospacedDigit())
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
            }
            .help(item.credit)
            Spacer(minLength: 0)
            action
        }
        .opacity(item.runs(on: model.mac) ? 1 : 0.45)
        .contextMenu {
            if model.installed.contains(item) {
                Button("Remove \(item.name)") { model.remove(item) }
            }
        }
    }

    private var facts: String {
        var parts = [Recommender.size(item), "\(item.languages.count) languages"]
        if let speed = model.preferences.speeds[item.id] {
            parts.append("\(Int(speed.rounded()))× faster than speech here")
        }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder
    private var action: some View {
        if !item.runs(on: model.mac) {
            Text("Not for this Mac").font(Theme.body).foregroundStyle(.secondary)
        } else if case .failed = step {
            Button("Try again") { model.install(item) }
        } else if step != nil {
            Button("Stop", action: model.stopInstalling)
        } else if model.current == item {
            Label("In use", systemImage: "checkmark").font(Theme.body)
        } else if model.installed.contains(item) {
            HStack {
                Button("Remove") { model.remove(item) }
                Button("Use") { model.use(item) }
            }
        } else {
            Button("Install") { model.install(item) }
                .disabled(!item.fits(on: model.mac))
                .help(item.fits(on: model.mac) ? "" : "Not enough free disk space")
        }
    }
}

private struct DictionaryPage: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Names and terms it gets wrong. Whenever it hears the first, it writes the second.")
                .font(Theme.body)
                .foregroundStyle(.secondary)
            ScrollView {
                VStack(spacing: 10) {
                    ForEach($model.preferences.replacements) { $entry in
                        HStack(spacing: 12) {
                            TextField("Hears", text: $entry.heard)
                            TextField("Writes", text: $entry.write)
                            Button {
                                model.preferences.replacements.removeAll { $0.id == entry.id }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Delete \(entry.heard)")
                        }
                        .textFieldStyle(.roundedBorder)
                    }
                    Button("Add a word") {
                        model.preferences.replacements.append(Replacement(heard: "", write: ""))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(2)
            }
        }
        .padding(.horizontal, 32)
        .padding(.bottom, 24)
    }
}

private struct SettingsPage: View {
    @Bindable var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Row(title: "Key to hold", detail: keyDetail) {
                    Picker("Key to hold", selection: $model.preferences.key) {
                        ForEach(DictationKey.allCases) { Text($0.name).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                Row(title: "Languages you speak", detail: languageDetail) {
                    LanguagePicker(codes: $model.preferences.languages)
                }
                Divider()
                toggle("Leave out um and uh", "Also mends repeated words. English only.", $model.preferences.removesFillers)
                toggle("Keep a history", "Your last 200 dictations, on this Mac only.", $model.preferences.keepsHistory)
                toggle("Play sounds", "A quiet tap when it starts and stops listening.", $model.preferences.playsSounds)
                toggle("Open at login", "So the key works as soon as you sit down.", $model.opensAtLogin)
                Divider()
                Row(title: "Microphone", detail: "To hear you. It is only on while you dictate.") {
                    if model.hearsYou { Granted() } else { Button("Allow", action: model.allowMicrophone) }
                }
                Row(title: "Accessibility", detail: "To notice the key you hold, and to type where your cursor is.") {
                    if model.canType { Granted() } else { Button("Allow", action: model.allowTyping) }
                }
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 28)
        }
    }

    private var keyDetail: String {
        if model.preferences.key == .function, DictationKey.globeKeyIsBusy {
            return "In System Settings, Keyboard, set “Press 🌐 key to” to Do Nothing, or macOS will react to it too."
        }
        return "Hold to talk, let go to type. Tap twice to talk hands-free, then once to finish. Escape cancels."
    }

    private var languageDetail: String {
        guard let current = model.current else { return "The recommended model depends on this." }
        let unknown = model.preferences.languages.filter { !current.languages.contains($0) }.map(Languages.name(of:))
        if unknown.isEmpty { return "\(current.name) knows \(model.preferences.languages.count == 1 ? "it" : "all of them")." }
        return "\(current.name) doesn't know \(unknown.formatted(.list(type: .or))). Pick a Whisper model in Models."
    }

    private func toggle(_ title: String, _ detail: String, _ value: Binding<Bool>) -> some View {
        Row(title: title, detail: detail) {
            Toggle(title, isOn: value).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }
}
