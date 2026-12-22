import CryptoKit
import Foundation
import MurMurCore

public enum InstallError: LocalizedError, Equatable {
    case offline
    case server(Int)
    case damaged(String)
    case diskFull

    public var errorDescription: String? {
        switch self {
        case .offline: "The download stopped. Check your internet connection, then try again. It picks up where it left off."
        case .server(let code): "The model site answered with error \(code). Try again in a few minutes."
        case .damaged: "The download arrived damaged and was discarded. Try again."
        case .diskFull: "The disk filled up. Free some space, then try again."
        }
    }
}

/// Downloads, checks and stores speech models.
///
/// Each model is fetched into "<id>.partial" and only renamed to "<id>" once every file matches its
/// published SHA-256, so a folder with the final name is always complete.
public final class ModelStore: Sendable {
    public static let shared = ModelStore()

    public let root: URL

    public init(root: URL? = nil) {
        self.root = root ?? AppFolder.url.appendingPathComponent("Models", isDirectory: true)
    }

    public func folder(for model: SpeechModel) -> URL {
        root.appendingPathComponent(model.id, isDirectory: true)
    }

    private func partialFolder(for model: SpeechModel) -> URL {
        root.appendingPathComponent(model.id + ".partial", isDirectory: true)
    }

    public func isInstalled(_ model: SpeechModel) -> Bool {
        FileManager.default.fileExists(atPath: folder(for: model).path)
    }

    public func remove(_ model: SpeechModel) throws {
        for url in [folder(for: model), partialFolder(for: model)]
        where FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    /// Installs a model, reporting bytes on disk so far. Cancel the task to pause; calling again resumes.
    public func install(_ model: SpeechModel, progress: @escaping @Sendable (Int64) -> Void) async throws {
        guard !isInstalled(model) else { return }
        try await install(model.source, into: partialFolder(for: model), progress: progress)
        try FileManager.default.moveItem(at: partialFolder(for: model), to: folder(for: model))
    }

    func install(_ source: ModelSource, into folder: URL, progress: @escaping @Sendable (Int64) -> Void) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Models can be downloaded again, so keep them out of Time Machine.
        var excluded = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? excluded.setResourceValues(values)

        var finished: Int64 = 0
        for file in source.files {
            try Task.checkCancellation()
            let target = folder.appendingPathComponent(file.path)
            let before = finished
            if !FileManager.default.fileExists(atPath: target.path) {
                try await fetch(file, from: source.url(for: file), to: target) { progress(before + $0) }
            }
            finished += file.bytes
            progress(finished)
        }
    }

    private func fetch(
        _ file: ModelFile, from url: URL, to target: URL, progress: @escaping @Sendable (Int64) -> Void
    ) async throws {
        let part = target.appendingPathExtension("part")
        try FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(), withIntermediateDirectories: true)

        var failures = 0
        while true {
            do {
                try await Transfer(url: url, file: part, expected: file.bytes, progress: progress).run()
                guard try Self.sha256(of: part) == file.sha256 else {
                    try? FileManager.default.removeItem(at: part)
                    throw InstallError.damaged(file.path)
                }
                try FileManager.default.moveItem(at: part, to: target)
                return
            } catch {
                if Task.isCancelled || error is CancellationError { throw CancellationError() }
                failures += 1
                // A second bad copy means the file itself changed, so don't fetch it five times.
                if case InstallError.damaged = error { failures += 3 }
                if case InstallError.diskFull = error { throw error }
                if case InstallError.server(let code) = error, (400..<500).contains(code), code != 408, code != 429 {
                    throw error
                }
                guard failures < 5 else { throw error }
                try await Task.sleep(for: .seconds(1 << failures))
            }
        }
    }

    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try autoreleasepool(invoking: { try handle.read(upToCount: 4 << 20) }), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// One HTTP download that appends to a file, continuing from whatever is already there.
private final class Transfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    // Everything below is touched only on `queue`, which is also the session's delegate queue.
    private let queue = OperationQueue()
    private let url: URL
    private let file: URL
    private let expected: Int64
    private let progress: @Sendable (Int64) -> Void

    private var continuation: CheckedContinuation<Void, Error>?
    private var task: URLSessionDataTask?
    private var handle: FileHandle?
    private var written: Int64 = 0
    private var reported: Int64 = 0
    private var failure: Error?
    private var cancelled = false

    init(url: URL, file: URL, expected: Int64, progress: @escaping @Sendable (Int64) -> Void) {
        self.url = url
        self.file = file
        self.expected = expected
        self.progress = progress
        queue.maxConcurrentOperationCount = 1
    }

    func run() async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.addOperation { self.start(continuation) }
            }
        } onCancel: {
            queue.addOperation {
                self.cancelled = true
                self.task?.cancel()
            }
        }
    }

    private func start(_ continuation: CheckedContinuation<Void, Error>) {
        do {
            if cancelled { throw CancellationError() }
            if !FileManager.default.fileExists(atPath: file.path) {
                FileManager.default.createFile(atPath: file.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: file)
            written = Int64(try handle.seekToEnd())
            if written > expected {
                try handle.truncate(atOffset: 0)
                written = 0
            }
            if written == expected {
                try handle.close()
                continuation.resume()
                return
            }
            self.handle = handle
            self.continuation = continuation

            var request = URLRequest(url: url)
            if written > 0 { request.setValue("bytes=\(written)-", forHTTPHeaderField: "Range") }
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 30
            configuration.timeoutIntervalForResource = 6 * 3600
            configuration.urlCache = nil
            let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
            let task = session.dataTask(with: request)
            self.task = task
            task.resume()
            session.finishTasksAndInvalidate()
        } catch {
            continuation.resume(throwing: error)
        }
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 206:
            completionHandler(.allow)
        case 200:
            // The server ignored the range and is sending the file from the start.
            do {
                try handle?.truncate(atOffset: 0)
                written = 0
                completionHandler(.allow)
            } catch {
                failure = error
                completionHandler(.cancel)
            }
        default:
            failure = InstallError.server(status)
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        do {
            try handle?.write(contentsOf: data)
            written += Int64(data.count)
            // Often enough for a smooth bar, not so often that it floods the main thread.
            if written - reported > 500_000 || written == expected {
                reported = written
                progress(written)
            }
        } catch {
            let code = (error as NSError).underlyingErrors.first.map { ($0 as NSError).code }
            failure = code == Int(ENOSPC) ? InstallError.diskFull : error
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        try? handle?.close()
        handle = nil
        let result: Error? =
            if cancelled { CancellationError() } else if let failure { failure } else if error != nil {
                InstallError.offline
            } else if written < expected { InstallError.offline } else { nil }
        if let result { continuation?.resume(throwing: result) } else { continuation?.resume() }
        continuation = nil
    }
}

public enum AppFolder {
    /// ~/Library/Application Support/MurMur Flow
    public static let url: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("MurMur Flow", isDirectory: true)
    }()
}
