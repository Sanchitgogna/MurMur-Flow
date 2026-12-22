import Foundation

public struct Recommendation: Equatable, Sendable {
    public let model: SpeechModel
    /// Why, in words that mention this Mac or these languages.
    public let reason: String
    /// False when even the smallest model would not leave 1 GB of disk free.
    public let fitsOnDisk: Bool
}

/// Picks the speech model for a Mac and the languages its owner speaks.
public enum Recommender {
    public static func recommend(for mac: HardwareProfile, languages: [String]) -> Recommendation {
        let ranked = ranking(for: mac, languages: languages)
        if let best = ranked.first(where: { $0.fits(on: mac) }) {
            let wanted = ranked[0]
            let reason =
                best == wanted
                ? reason(for: best, mac: mac, languages: languages)
                : "\(wanted.name) would suit this Mac better, but it needs \(size(wanted)) and the disk is nearly full."
            return Recommendation(model: best, reason: reason, fitsOnDisk: true)
        }
        return Recommendation(
            model: .whisperBase,
            reason: "The disk is nearly full. Free up at least 1.1 GB to install a speech model.",
            fitsOnDisk: false)
    }

    /// Every model that runs on this Mac and knows these languages, best first.
    public static func ranking(for mac: HardwareProfile, languages: [String]) -> [SpeechModel] {
        var order: [SpeechModel]
        if mac.isAppleSilicon {
            // Turbo gives up accuracy outside the big languages, so a chip that can carry Large should.
            order = [.parakeetUltra]
            order += mac.isHighEnd ? [.whisperLarge, .whisperTurbo] : [.whisperTurbo, .whisperLarge]
            order += [.whisperSmall, .whisperBase]
        } else {
            // Whisper runs on the processor alone here. Two-core Intel Macs can't keep up with Small.
            order = mac.performanceCores >= 4 && mac.memoryGB >= 8
                ? [.whisperSmall, .whisperBase] : [.whisperBase, .whisperSmall]
        }
        return order.filter { $0.runs(on: mac) && $0.understands(languages) }
    }

    private static func reason(for model: SpeechModel, mac: HardwareProfile, languages: [String]) -> String {
        let missing = languages.filter { !Languages.parakeet.contains($0) }.map(Languages.name(of:))
        let needs = missing.isEmpty ? "" : "You speak \(list(missing)), which Parakeet doesn't know. "
        switch model {
        case .parakeetUltra:
            return "It runs on the \(mac.shortChip)'s Neural Engine, so your words land moments after you stop talking."
        case .whisperLarge:
            return needs + "The \(mac.shortChip) has the graphics power for the most accurate model that does."
        case .whisperTurbo:
            return needs + "Turbo does, and the \(mac.shortChip) runs it comfortably."
        case .whisperSmall:
            return "It's the most accurate model an Intel Mac can run quickly enough to dictate with."
        case .whisperBase:
            return "It's the only model quick enough for this processor. Expect to fix a few words."
        }
    }

    /// Turns a timed test on the real machine into advice. `speed` is seconds of speech per second of work.
    /// Returns a quicker model when this one would keep people waiting.
    public static func quickerModel(
        than model: SpeechModel, measuredSpeed speed: Double, on mac: HardwareProfile, languages: [String]
    ) -> SpeechModel? {
        guard speed < 4 else { return nil }
        return ranking(for: mac, languages: languages)
            .filter { $0.source.totalBytes < model.source.totalBytes && $0 != model && $0.fits(on: mac) }
            .max { $0.source.totalBytes < $1.source.totalBytes }
    }

    public static func size(_ model: SpeechModel) -> String { size(bytes: model.source.totalBytes) }

    /// "631 MB", "1.1 GB". Decimal units, like Finder.
    public static func size(bytes: Int64) -> String {
        let mb = Double(bytes) / 1_000_000
        if mb < 1_000 { return "\(Int(mb.rounded())) MB" }
        return "\((mb / 100).rounded() / 10) GB"
    }

    private static func list(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }
}
