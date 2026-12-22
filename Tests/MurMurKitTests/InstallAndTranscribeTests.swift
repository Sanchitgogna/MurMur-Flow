import Foundation
import MurMurCore
import Testing

@testable import MurMurKit

private let expected = "ask not what your country can do for you"
private let sample = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("../../Resources/sample.wav")

private func temporaryStore() -> ModelStore {
    ModelStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("murmur-\(UUID().uuidString)"))
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Int64] = []
    func add(_ value: Int64) { lock.withLock { stored.append(value) } }
    var values: [Int64] { lock.withLock { stored } }
}

/// These download real models, so they need a network and a minute or two.
@Suite(.serialized) struct InstallAndTranscribeTests {
    @Test func readsThisMac() {
        let mac = HardwareProbe.read()
        print("Mac: \(mac)")
        #expect(mac.memoryGB >= 4 && mac.performanceCores >= 1 && mac.freeDiskBytes > 0)
        #if arch(arm64)
            #expect(mac.isAppleSilicon)
        #endif
    }

    @Test func resamplesFilesToSixteenKilohertz() throws {
        let samples = try AudioFile.samples(from: sample)
        #expect(samples.count == 176_000)
    }

    @Test func aPausedDownloadContinuesAndWhisperTranscribes() async throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.root) }

        let first = Counter()
        let paused = Task { try await store.install(.whisperBase) { first.add($0) } }
        while (first.values.last ?? 0) < 5_000_000 { try await Task.sleep(for: .milliseconds(5)) }
        paused.cancel()
        await #expect(throws: CancellationError.self) { try await paused.value }
        #expect(!store.isInstalled(.whisperBase))

        let second = Counter()
        try await store.install(.whisperBase) { second.add($0) }
        #expect(store.isInstalled(.whisperBase))
        #expect(try #require(second.values.first) >= 5_000_000)
        #expect(second.values.last == SpeechModel.whisperBase.source.totalBytes)

        let engine = try await SpeechEngines.load(
            .whisperBase, from: store.folder(for: .whisperBase), on: HardwareProbe.read())
        let samples = try AudioFile.samples(from: sample)
        let start = ContinuousClock.now
        let result = try await engine.transcribe(samples, languages: ["en", "hi"], vocabulary: [])
        print("Whisper Base in \(ContinuousClock.now - start): \(result)")
        #expect(result.text.lowercased().contains(expected))
        #expect(result.language == "en")

        // The shortest thing someone might say must not be rejected.
        _ = try await engine.transcribe(Array(samples[5_000..<9_000]), languages: ["en"], vocabulary: ["MurMur"])
        try store.remove(.whisperBase)
        #expect(!store.isInstalled(.whisperBase))
    }

    @Test func aDamagedFileIsRefused() async throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        let real = SpeechModel.parakeetUltra.source
        let file = try #require(real.files.first { $0.path == "Preprocessor.mlmodelc/metadata.json" })
        let wrong = ModelSource(
            repository: real.repository, revision: real.revision,
            files: [ModelFile(path: file.path, bytes: file.bytes, sha256: String(repeating: "0", count: 64))])
        let folder = store.root.appendingPathComponent("test")
        await #expect(throws: InstallError.damaged(file.path)) {
            try await store.install(wrong, into: folder) { _ in }
        }
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent(file.path).path))
    }

    @Test(.enabled(if: HardwareProbe.read().isAppleSilicon)) func parakeetTranscribes() async throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        try await store.install(.parakeetUltra) { _ in }
        let engine = try await SpeechEngines.load(
            .parakeetUltra, from: store.folder(for: .parakeetUltra), on: HardwareProbe.read())
        let samples = try AudioFile.samples(from: sample)
        for _ in 0..<2 {
            let start = ContinuousClock.now
            let result = try await engine.transcribe(samples, languages: ["en"], vocabulary: [])
            print("Parakeet Ultra in \(ContinuousClock.now - start): \(result)")
            #expect(result.text.lowercased().contains(expected))
        }
        _ = try await engine.transcribe(Array(samples[5_000..<9_000]), languages: ["en", "de"], vocabulary: [])
    }
}
