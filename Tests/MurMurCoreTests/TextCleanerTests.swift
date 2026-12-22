import Testing

@testable import MurMurCore

@Suite struct TextCleanerTests {
    let cleaner = TextCleaner()

    @Test(arguments: [
        ("Um, so I think we should go.", "So I think we should go."),
        ("So, um, yes.", "So, yes."),
        ("I uh want the, uh, blue one", "I want the, blue one"),
        ("Done. Um, next one.", "Done. Next one."),
        ("Um. Then we left.", "Then we left."),
        ("Um, uh, hello there", "Hello there"),
        ("I went home, um.", "I went home."),
        ("The the plan is fine", "The plan is fine"),
        ("What the problem is is this.", "What the problem is is this."),
        ("I I think it's it's good", "I think it's good"),
        ("Cut it to 5 mm, uh-huh.", "Cut it to 5 mm, uh-huh."),
        ("I know that that is very very true.", "I know that that is very very true."),
        ("The umbrella hums.", "The umbrella hums."),
    ])
    func englishFillers(raw: String, expected: String) {
        #expect(cleaner.clean(raw, language: "en") == expected)
    }

    @Test func leavesOtherLanguagesAlone() {
        // "um" is an ordinary word in both.
        #expect(cleaner.clean("Preciso de um carro.", language: "pt") == "Preciso de um carro.")
        #expect(cleaner.clean("Wir treffen uns um acht.", language: "de") == "Wir treffen uns um acht.")
        #expect(cleaner.clean("Um, hello", language: nil) == "Um, hello")
    }

    @Test func dropsWhisperSoundNotes() {
        #expect(cleaner.clean("[BLANK_AUDIO]", language: "en") == "")
        #expect(cleaner.clean(" (music playing) Hello ♪", language: "en") == "Hello")
        #expect(cleaner.clean("Call me (after six).", language: "en") == "Call me (after six).")
    }

    @Test func lineBreaksOnlyWhenSpokenAlone() {
        #expect(cleaner.clean("Hi Sam. New line. how are you?", language: "en") == "Hi Sam.\nHow are you?")
        #expect(cleaner.clean("First point, new paragraph, second point", language: "en") == "First point\n\nSecond point")
        #expect(cleaner.clean("We launched a new line of shoes.", language: "en") == "We launched a new line of shoes.")
    }

    @Test func replacements() {
        let custom = TextCleaner(replacements: [
            Replacement(heard: "mur mur", write: "MurMur"), Replacement(heard: "c++", write: "C++"),
            Replacement(heard: "cost", write: "$1"), Replacement(heard: "  ", write: "x"),
        ])
        #expect(custom.clean("I use Mur Mur and c++.", language: "en") == "I use MurMur and C++.")
        #expect(custom.clean("The cost of costume", language: "en") == "The $1 of costume")
    }

    @Test func fitsTheTextAroundTheCaret() {
        #expect(TextCleaner.fit("Hello", after: nil) == "Hello")
        #expect(TextCleaner.fit("Hello", after: ".") == " Hello")
        #expect(TextCleaner.fit("Hello", after: " ") == "Hello")
        #expect(TextCleaner.fit("Hello", after: "\n") == "Hello")
        #expect(TextCleaner.fit("hello", after: "(") == "hello")
        #expect(TextCleaner.fit(", and", after: "a") == ", and")
    }
}
