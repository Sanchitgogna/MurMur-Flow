import FluidAudio
import Foundation
import MurMurCore
import whisper

public struct Transcript: Sendable {
    public var text: String
    /// Two-letter code, when the engine worked it out.
    public var language: String?
}

public enum EngineError: LocalizedError {
    case cannotLoad(SpeechModel)
    case failed

    public var errorDescription: String? {
        switch self {
        case .cannotLoad(let model): "\(model.name) won't open. Remove it in Models and install it again."
        case .failed: "The speech model stopped part-way. Try again."
        }
    }
}

/// A loaded model that turns 16 kHz mono samples into text. Neither engine uses the network.
public protocol SpeechEngine: Sendable {
    /// - Parameters:
    ///   - languages: what the speaker uses. With one entry there is nothing to detect.
    ///   - vocabulary: unusual spellings to lean towards, where the engine supports it.
    func transcribe(_ samples: [Float], languages: [String], vocabulary: [String]) async throws -> Transcript
}

public enum SpeechEngines {
    public static func load(_ model: SpeechModel, from folder: URL, on mac: HardwareProfile) async throws
        -> any SpeechEngine
    {
        // Loading blocks for seconds, longer the first time Core ML prepares a model for the Neural Engine.
        try await Task.detached(priority: .userInitiated) { () -> any SpeechEngine in
            switch model.engine {
            case .parakeet: return try await ParakeetEngine(folder: folder)
            case .whisper: return try WhisperEngine(model: model, folder: folder, mac: mac)
            }
        }.value
    }
}

actor ParakeetEngine: SpeechEngine {
    private let manager: AsrManager

    init(folder: URL) async throws {
        // `loadLocal` reads this exact folder and, unlike `load`, never reaches for the network.
        let models = try AsrModels.loadLocal(from: folder, version: .ultra)
        manager = AsrManager(config: .default)
        try await manager.loadModels(models)
    }

    func transcribe(_ samples: [Float], languages: [String], vocabulary: [String]) async throws -> Transcript {
        // Very short clips are rejected, and a little silence at the end keeps the last word whole.
        let padded = samples + [Float](repeating: 0, count: max(4_800, 16_000 - samples.count))
        var state = try TdtDecoderState(decoderLayers: await manager.decoderLayerCount)
        let hint = languages.count == 1 ? Language(rawValue: languages[0]) : nil
        let result = try await manager.transcribe(padded, decoderState: &state, language: hint)
        return Transcript(text: result.text, language: languages.count == 1 ? languages[0] : nil)
    }
}

final class WhisperEngine: SpeechEngine, @unchecked Sendable {
    // whisper.cpp contexts are not thread-safe, so every call goes through this queue.
    private let queue = DispatchQueue(label: "murmur.whisper", qos: .userInitiated)
    private let context: OpaquePointer
    private let threads: Int32

    init(model: SpeechModel, folder: URL, mac: HardwareProfile) throws {
        whisper_log_set({ _, _, _ in }, nil)
        var parameters = whisper_context_default_params()
        // Metal on Intel Macs is slower than the processor for these models, and unreliable.
        parameters.use_gpu = mac.isAppleSilicon
        parameters.flash_attn = mac.isAppleSilicon
        let file = folder.appendingPathComponent(model.source.files[0].path)
        guard let context = whisper_init_from_file_with_params(file.path, parameters) else {
            throw EngineError.cannotLoad(model)
        }
        self.context = context
        threads = Int32(min(max(mac.performanceCores, 2), 8))
    }

    deinit { whisper_free(context) }

    func transcribe(_ samples: [Float], languages: [String], vocabulary: [String]) async throws -> Transcript {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try self.run(samples, languages, vocabulary) }) }
        }
    }

    private func run(_ samples: [Float], _ languages: [String], _ vocabulary: [String]) throws -> Transcript {
        // Whisper needs at least a second of audio.
        let padded = samples + [Float](repeating: 0, count: max(4_800, 17_600 - samples.count))
        let language = languages.count == 1 ? languages[0] : detect(padded, among: languages)

        var parameters = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        parameters.n_threads = threads
        parameters.no_timestamps = true
        parameters.no_context = true
        parameters.suppress_nst = true
        parameters.print_progress = false
        parameters.print_realtime = false
        parameters.print_timestamps = false
        parameters.print_special = false

        let status = language.withCString { languagePointer in
            vocabulary.joined(separator: ", ").withCString { promptPointer in
                parameters.language = languagePointer
                parameters.initial_prompt = vocabulary.isEmpty ? nil : promptPointer
                return whisper_full(context, parameters, padded, Int32(padded.count))
            }
        }
        guard status == 0 else { throw EngineError.failed }

        var bytes: [UInt8] = []
        for segment in 0..<whisper_full_n_segments(context) {
            if let text = whisper_full_get_segment_text(context, segment) {
                bytes += UnsafeRawBufferPointer(start: text, count: strlen(text))
            }
        }
        // Joined as bytes first: a character can be split across two segments.
        let text = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return Transcript(text: text, language: language)
    }

    /// Whisper's own detection considers all its languages and mixes up close ones, such as Hindi and Urdu.
    /// Choosing only among the languages this person speaks avoids that.
    private func detect(_ samples: [Float], among languages: [String]) -> String {
        guard !languages.isEmpty,
            whisper_pcm_to_mel(context, samples, Int32(samples.count), threads) == 0
        else { return languages.first ?? "auto" }
        var chances = [Float](repeating: 0, count: Int(whisper_lang_max_id()) + 1)
        guard whisper_lang_auto_detect(context, 0, threads, &chances) >= 0 else { return languages[0] }
        return languages.max { chance(of: $0, chances) < chance(of: $1, chances) } ?? languages[0]
    }

    private func chance(of language: String, _ chances: [Float]) -> Float {
        let id = Int(whisper_lang_id(language))
        return chances.indices.contains(id) ? chances[id] : -1
    }
}
