import MurMurCore
import SwiftUI

/// Two voices: the app speaks in the system font, and anything the person said is set in New York.
enum Theme {
    static let ground = Color(nsColor: .textBackgroundColor)
    static let body = Font.system(size: 13)
    static let title = Font.system(size: 26, weight: .semibold)

    static func spoken(_ size: CGFloat) -> Font { .system(size: size, design: .serif) }
}

/// A label, a sentence, and something to do about it.
struct Row<Trailing: View>: View {
    let title: String
    let detail: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.body.weight(.medium))
                Text(detail)
                    .font(Theme.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            trailing
        }
    }
}

struct Granted: View {
    var body: some View {
        Label("Allowed", systemImage: "checkmark")
            .font(Theme.body)
            .foregroundStyle(.secondary)
    }
}

/// "English, Hindi", opening a searchable list.
struct LanguagePicker: View {
    @Binding var codes: [String]
    @State private var isOpen = false
    @State private var search = ""

    var body: some View {
        Button(codes.map(Languages.name(of:)).joined(separator: ", ")) { isOpen = true }
            .popover(isPresented: $isOpen, arrowEdge: .bottom) { list }
            .accessibilityLabel("Languages you speak")
    }

    private var matches: [String] {
        let all = Languages.whisper.sorted { Languages.name(of: $0) < Languages.name(of: $1) }
        // Chosen ones first, so they are easy to take off again.
        let ordered = codes + all.filter { !codes.contains($0) }
        return search.isEmpty
            ? ordered : ordered.filter { Languages.name(of: $0).localizedCaseInsensitiveContains(search) }
    }

    private var list: some View {
        VStack(spacing: 0) {
            TextField("Search languages", text: $search)
                .textFieldStyle(.roundedBorder)
                .padding(12)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(matches, id: \.self) { code in
                        Toggle(Languages.name(of: code), isOn: chosen(code))
                            // The last one stays: a model has to listen for something.
                            .disabled(codes == [code])
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
        }
        .frame(width: 240, height: 320)
    }

    private func chosen(_ code: String) -> Binding<Bool> {
        Binding(
            get: { codes.contains(code) },
            set: { on in
                if on { codes.append(code) } else { codes.removeAll { $0 == code } }
            })
    }
}
