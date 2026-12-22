import Foundation

public struct ModelFile: Equatable, Sendable {
    public let path: String
    public let bytes: Int64
    public let sha256: String

    public init(path: String, bytes: Int64, sha256: String) {
        self.path = path
        self.bytes = bytes
        self.sha256 = sha256
    }
}

/// Files at one exact revision of a Hugging Face repository, so an install is the same on every Mac.
public struct ModelSource: Equatable, Sendable {
    public let repository: String
    public let revision: String
    public let files: [ModelFile]

    public init(repository: String, revision: String, files: [ModelFile]) {
        self.repository = repository
        self.revision = revision
        self.files = files
    }

    public var totalBytes: Int64 { files.reduce(0) { $0 + $1.bytes } }

    public func url(for file: ModelFile) -> URL {
        URL(string: "https://huggingface.co/\(repository)/resolve/\(revision)/\(file.path)")!
    }
}

/// The speech models MurMur Flow can install.
public enum SpeechModel: String, CaseIterable, Codable, Sendable, Identifiable {
    case parakeetUltra = "parakeet-ultra"
    case whisperLarge = "whisper-large-v3"
    case whisperTurbo = "whisper-large-v3-turbo"
    case whisperSmall = "whisper-small"
    case whisperBase = "whisper-base"

    public enum Engine: Sendable { case parakeet, whisper }

    public var id: String { rawValue }

    public var engine: Engine { self == .parakeetUltra ? .parakeet : .whisper }

    public var name: String {
        switch self {
        case .parakeetUltra: "Parakeet Ultra"
        case .whisperLarge: "Whisper Large"
        case .whisperTurbo: "Whisper Turbo"
        case .whisperSmall: "Whisper Small"
        case .whisperBase: "Whisper Base"
        }
    }

    /// One line on when to pick it.
    public var blurb: String {
        switch self {
        case .parakeetUltra: "Quickest by far, and accurate in 25 European languages."
        case .whisperLarge: "The most careful with other languages. Best on a Pro or Max chip."
        case .whisperTurbo: "Nearly as accurate as Large, and several times quicker."
        case .whisperSmall: "Light enough for Intel Macs. Misses more unusual words."
        case .whisperBase: "Smallest. For old Macs or a nearly full disk."
        }
    }

    public var credit: String {
        switch self {
        case .parakeetUltra: "NVIDIA, tuned by Moondream, converted by Fluid Inference. CC BY 4.0"
        default: "OpenAI, converted by the whisper.cpp project. MIT"
        }
    }

    public var source: ModelSource {
        switch self {
        case .parakeetUltra: .parakeetUltra
        case .whisperLarge: .whisperLarge
        case .whisperTurbo: .whisperTurbo
        case .whisperSmall: .whisperSmall
        case .whisperBase: .whisperBase
        }
    }

    public var languages: Set<String> {
        engine == .parakeet ? Languages.parakeet : Languages.whisper
    }

    public func understands(_ codes: [String]) -> Bool {
        codes.allSatisfy(languages.contains)
    }

    /// Parakeet needs the Neural Engine; the two largest Whisper models need Metal on Apple silicon.
    public func runs(on mac: HardwareProfile) -> Bool {
        switch self {
        case .parakeetUltra, .whisperTurbo: mac.isAppleSilicon
        case .whisperLarge: mac.isAppleSilicon && mac.memoryGB >= 16
        case .whisperSmall, .whisperBase: true
        }
    }

    /// Room for the download plus 1 GB so the install never fills the disk.
    public func fits(on mac: HardwareProfile) -> Bool {
        mac.freeDiskBytes >= source.totalBytes + 1_000_000_000
    }
}
