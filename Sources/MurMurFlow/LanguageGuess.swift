import NaturalLanguage

/// Works out which of the speaker's languages a transcript is in. Parakeet doesn't say.
enum LanguageGuess {
    static func of(_ text: String, among languages: [String]) -> String? {
        if languages.count <= 1 { return languages.first }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = languages.map { NLLanguage($0) }
        recognizer.processString(text)
        return recognizer.dominantLanguage?.rawValue
    }
}
