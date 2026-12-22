import Testing

@testable import MurMurCore

private func mac(
    _ chip: String = "Apple M2", memory: UInt64 = 16, cores: Int = 4, gpu: Int = 8, free: Int64 = 100_000_000_000
) -> HardwareProfile {
    HardwareProfile(
        modelName: "MacBook Air (13-inch, M2, 2022)", chip: chip, isAppleSilicon: chip.hasPrefix("Apple"),
        memoryBytes: memory * 1_073_741_824, performanceCores: cores, gpuCores: gpu, freeDiskBytes: free,
        systemVersion: "26.2")
}
private let i7 = "Intel(R) Core(TM) i7-9750H CPU @ 2.60GHz"

@Suite struct RecommenderTests {
    @Test func appleSiliconWithEuropeanLanguagesGetsParakeet() {
        for chip in ["Apple M1", "Apple M2", "Apple M4 Max"] {
            #expect(Recommender.recommend(for: mac(chip), languages: ["en", "de"]).model == .parakeetUltra)
        }
        #expect(Recommender.recommend(for: mac(memory: 8), languages: ["en"]).model == .parakeetUltra)
    }

    @Test func languageOutsideParakeetGetsWhisperAndSaysWhy() {
        let pick = Recommender.recommend(for: mac(), languages: ["en", "hi"])
        #expect(pick.model == .whisperTurbo)
        #expect(pick.reason == "You speak Hindi, which Parakeet doesn't know. Turbo does, and the M2 runs it comfortably.")
    }

    @Test func largeOnlyWhereItKeepsUp() {
        #expect(Recommender.recommend(for: mac("Apple M4 Max", memory: 48, gpu: 40), languages: ["hi"]).model == .whisperLarge)
        #expect(Recommender.recommend(for: mac("Apple M3 Pro", memory: 8, gpu: 18), languages: ["hi"]).model == .whisperTurbo)
        #expect(!SpeechModel.whisperLarge.runs(on: mac(memory: 8)))
    }

    @Test func intelNeverGetsAModelItCannotRun() {
        #expect(Recommender.recommend(for: mac(i7, cores: 6), languages: ["en"]).model == .whisperSmall)
        #expect(Recommender.recommend(for: mac(i7, cores: 2), languages: ["en"]).model == .whisperBase)
        #expect(Recommender.ranking(for: mac(i7, cores: 6), languages: ["en"]) == [.whisperSmall, .whisperBase])
    }

    @Test func nearlyFullDiskStepsDownThenStops() {
        let tight = Recommender.recommend(for: mac(free: 1_300_000_000), languages: ["en"])
        #expect(tight.model == .whisperSmall && tight.fitsOnDisk)
        #expect(tight.reason.contains("Parakeet Ultra would suit this Mac better"))
        #expect(!Recommender.recommend(for: mac(free: 500_000_000), languages: ["en"]).fitsOnDisk)
    }

    @Test func slowMeasuredSpeedSuggestsSomethingSmaller() {
        let old = mac(i7, cores: 6)
        #expect(Recommender.quickerModel(than: .whisperSmall, measuredSpeed: 1.5, on: old, languages: ["en"]) == .whisperBase)
        #expect(Recommender.quickerModel(than: .whisperSmall, measuredSpeed: 9, on: old, languages: ["en"]) == nil)
        #expect(Recommender.quickerModel(than: .whisperBase, measuredSpeed: 1, on: old, languages: ["en"]) == nil)
        // Never trades away a language to gain speed.
        #expect(Recommender.quickerModel(than: .whisperLarge, measuredSpeed: 2, on: mac(), languages: ["hi"]) == .whisperTurbo)
    }

    @Test func describesTheMac() {
        #expect(mac().summary == "MacBook Air, M2, 16 GB")
        #expect(mac(i7).shortChip == "Core i7")
        #expect(Recommender.size(.parakeetUltra) == "632 MB")
        #expect(Recommender.size(.whisperLarge) == "1.1 GB")
    }

    @Test func readsMacLanguageSettings() {
        #expect(Languages.codes(from: ["en-IN", "hi-IN", "en-US"]) == ["en", "hi"])
        #expect(Languages.codes(from: ["zh-Hans-CN", "nb-NO"]) == ["zh", "no"])
        #expect(Languages.codes(from: ["tlh"]) == ["en"])
        #expect(Languages.parakeet.count == 25 && Languages.parakeet.isSubset(of: Languages.whisper))
    }

    @Test func everyModelFileIsPinnedAndChecksummed() {
        for model in SpeechModel.allCases {
            #expect(model.source.revision.count == 40)
            #expect(!model.source.files.isEmpty)
            #expect(model.source.files.allSatisfy { $0.sha256.count == 64 && $0.bytes > 0 && !$0.path.contains("..") })
        }
    }
}
