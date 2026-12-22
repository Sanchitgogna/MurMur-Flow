import Foundation

public enum Languages {
    /// The 25 languages Parakeet was trained on.
    public static let parakeet: Set<String> = [
        "bg", "cs", "da", "de", "el", "en", "es", "et", "fi", "fr", "hr", "hu", "it",
        "lt", "lv", "mt", "nl", "pl", "pt", "ro", "ru", "sk", "sl", "sv", "uk",
    ]

    public static let whisper: Set<String> = [
        "af", "am", "ar", "as", "az", "ba", "be", "bg", "bn", "bo", "br", "bs", "ca", "cs", "cy", "da", "de",
        "el", "en", "es", "et", "eu", "fa", "fi", "fo", "fr", "gl", "gu", "ha", "haw", "he", "hi", "hr", "ht",
        "hu", "hy", "id", "is", "it", "ja", "jw", "ka", "kk", "km", "kn", "ko", "la", "lb", "ln", "lo", "lt",
        "lv", "mg", "mi", "mk", "ml", "mn", "mr", "ms", "mt", "my", "ne", "nl", "nn", "no", "oc", "pa", "pl",
        "ps", "pt", "ro", "ru", "sa", "sd", "si", "sk", "sl", "sn", "so", "sq", "sr", "su", "sv", "sw", "ta",
        "te", "tg", "th", "tk", "tl", "tr", "tt", "uk", "ur", "uz", "vi", "yi", "yo", "zh",
    ]

    /// Codes macOS uses that the models spell differently.
    private static let aliases = ["nb": "no", "fil": "tl", "iw": "he", "in": "id", "jv": "jw", "cmn": "zh"]

    /// Reduces macOS language settings such as "en-IN" or "zh-Hans-CN" to the codes models use,
    /// keeping their order and dropping any that no model knows.
    public static func codes(from preferred: [String]) -> [String] {
        var seen: [String] = []
        for tag in preferred {
            let base = tag.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? ""
            let code = aliases[base] ?? base
            if whisper.contains(code), !seen.contains(code) { seen.append(code) }
        }
        return seen.isEmpty ? ["en"] : seen
    }

    /// "Hindi" for "hi", in English to match the rest of the app.
    public static func name(of code: String) -> String {
        let names = ["jw": "Javanese", "tl": "Filipino", "no": "Norwegian", "nn": "Norwegian Nynorsk", "haw": "Hawaiian"]
        return names[code] ?? Locale(identifier: "en").localizedString(forLanguageCode: code) ?? code
    }
}
