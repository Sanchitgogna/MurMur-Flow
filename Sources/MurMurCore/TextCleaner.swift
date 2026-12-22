import Foundation

public struct Replacement: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var heard: String
    public var write: String

    public init(id: UUID = UUID(), heard: String, write: String) {
        self.id = id
        self.heard = heard
        self.write = write
    }
}

/// Tidies a raw transcript. Fixed rules only, so it never changes what someone meant to say.
public struct TextCleaner: Sendable {
    public var removesFillers: Bool
    public var replacements: [Replacement]

    public init(removesFillers: Bool = true, replacements: [Replacement] = []) {
        self.removesFillers = removesFillers
        self.replacements = replacements
    }

    /// `language` is a two-letter code. "Um" is a word in Portuguese and German and "er" is "he" in
    /// German, so fillers are only removed from English.
    public func clean(_ raw: String, language: String?) -> String {
        var text = Self.dropNonSpeech(raw)
        if removesFillers, language == "en" {
            text = Self.dropFillers(text)
            text = Self.dropRepeats(text)
        }
        text = Self.applyLineBreaks(text)
        for replacement in replacements {
            text = Self.apply(replacement, to: text)
        }
        return Self.tidy(text)
    }

    /// Whisper describes sounds it hears: "[BLANK_AUDIO]", "(music)", "♪".
    private static func dropNonSpeech(_ text: String) -> String {
        text.replacing(#/\[[^\]]*\]|♪+/#, with: "")
            .replacing(#/(?i)\((?:music|applause|laughter|laughs|silence|inaudible|coughs|sighs|[a-z ]+ (?:playing|noise|sounds?))\)/#, with: "")
    }

    /// "So, um, yes" becomes "So, yes". "Um, so I think" becomes "So I think".
    private static func dropFillers(_ text: String) -> String {
        let filler = #/(?i)(,?)(\s*)\b((?:u+m+|u+h+|uh+m+|e+r+m+|hm{2,}|m{3,})(?:[,.…\s]+(?:u+m+|u+h+|uh+m+|e+r+m+|hm{2,}|m{3,}))*)\b(?!-)(,|\.{3}|…|\.)?\s*(\w?)/#
        return text.replacing(filler, with: { match in
            let (_, commaBefore, lead, spoken, after, next) = match.output
            let startsSentence = spoken.first?.isUppercase == true
            var out = ""
            if after == ".", !startsSentence { out = "." }
            if after == ",", !commaBefore.isEmpty { out = "," }
            // Joined words need the space that sat on either side of the filler.
            if !lead.isEmpty { out += " " }
            return out + (startsSentence ? next.uppercased() : String(next))
        })
    }

    /// "I I think the the" becomes "I think the". Limited to small words, because "that that",
    /// "is is" and "very very" are often meant.
    /// NSRegularExpression because Swift's back-references ignore the case-insensitive flag.
    private static let repeats = try! NSRegularExpression(
        pattern: #"\b(i|the|a|an|to|of|and|we|he|she|they|it's|i'm|in|for|but)(?:,?\s+\1)+\b"#, options: .caseInsensitive)

    private static func dropRepeats(_ text: String) -> String {
        repeats.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "$1")
    }

    /// "New line" and "new paragraph", only when said as their own phrase.
    /// "A new line of shoes" is left alone.
    private static func applyLineBreaks(_ text: String) -> String {
        text.replacing(#/(?i)(^|[.,!?;:])\s*new (line|paragraph)\s*(?:[.,!?;:]+|$)\s*(\w?)/#, with: { match in
            let before = match.output.1 == "," ? "" : String(match.output.1)
            let gap = match.output.2.lowercased() == "line" ? "\n" : "\n\n"
            return before + gap + match.output.3.uppercased()
        })
    }

    private static func apply(_ replacement: Replacement, to text: String) -> String {
        let heard = replacement.heard.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !heard.isEmpty else { return text }
        let pattern = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: heard) + "(?![\\p{L}\\p{N}])"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return text }
        return regex.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text),
            withTemplate: NSRegularExpression.escapedTemplate(for: replacement.write))
    }

    private static func tidy(_ text: String) -> String {
        text.replacing(#/[ \t]{2,}/#, with: " ")
            .replacing(#/[ \t]+([.,!?;:])/#, with: { $0.output.1 })
            .replacing(#/[ \t]*\n[ \t]*/#, with: { $0.output.trimmingCharacters(in: CharacterSet(charactersIn: " \t")) })
            .trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
    }

    /// Fits a transcript to the text already in front of the caret.
    public static func fit(_ text: String, after previous: Character?) -> String {
        guard let previous, let first = text.first, !first.isNewline else { return text }
        if previous.isWhitespace || "([{\"'“‘/@#-—".contains(previous) { return text }
        if ".,!?;:)".contains(first) { return text }
        return " " + text
    }
}
