import AVFoundation
import MurMurCore

public enum MicrophoneError: LocalizedError {
    case missing

    public var errorDescription: String? { "No microphone found. Choose one in System Settings, Sound, Input." }
}

/// Supplies 16 kHz mono samples from the current input device while it runs, and nothing otherwise.
public final class Microphone: @unchecked Sendable {
    public typealias Handler = @Sendable ([Float]) -> Void

    // `engine`, `handler` and `observer` are touched only on `queue`.
    private let queue = DispatchQueue(label: "murmur.microphone", qos: .userInteractive)
    private var engine: AVAudioEngine?
    private var handler: Handler?
    private var observer: NSObjectProtocol?
    private var playback: Task<Void, Never>?

    /// A recording to use in place of the microphone, for automated tests on Macs that have none.
    private let stand: URL?

    public init(standIn: URL? = nil) { stand = standIn }

    /// Starts capture. `failed` is called instead of `handler` if there is no usable input.
    public func start(_ handler: @escaping Handler, failed: @escaping @Sendable (Error) -> Void) {
        queue.async { [self] in
            if let stand {
                playback = Task { await Self.play(stand, into: handler) }
                return
            }
            self.handler = handler
            do { try open() } catch { failed(error) }
        }
    }

    /// Stops capture and waits for it, so no samples arrive afterwards.
    public func stop() async {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                playback?.cancel()
                playback = nil
                close()
                handler = nil
                continuation.resume()
            }
        }
    }

    private func open() throws {
        // A new engine each time follows whatever input device is current.
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0, let handler else { throw MicrophoneError.missing }
        guard let resampler = Resampler(from: format) else { throw MicrophoneError.missing }

        input.installTap(onBus: 0, bufferSize: 1_024, format: format) { buffer, _ in
            let samples = resampler.convert(buffer)
            if !samples.isEmpty { handler(samples) }
        }
        engine.prepare()
        try engine.start()
        self.engine = engine

        // Plugging in headphones mid-sentence stops the engine. Carry on with the new device.
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            self?.queue.async {
                guard let self, self.engine != nil else { return }
                self.close()
                try? self.open()
            }
        }
    }

    private func close() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    private static func play(_ url: URL, into handler: Handler) async {
        guard let samples = try? AudioFile.samples(from: url) else { return }
        let started = ContinuousClock.now
        for (index, start) in stride(from: 0, to: samples.count, by: 320).enumerated() {
            handler(Array(samples[start..<min(start + 320, samples.count)]))
            try? await Task.sleep(until: started + .milliseconds(20 * (index + 1)))
            if Task.isCancelled { return }
        }
        // Then silence, like a real microphone in a quiet room.
        while !Task.isCancelled {
            handler([Float](repeating: 0, count: 320))
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
}

/// Converts any input format to 16 kHz mono, keeping filter state between buffers.
final class Resampler {
    private let converter: AVAudioConverter
    private let output: AVAudioFormat
    private let ratio: Double

    init?(from format: AVAudioFormat) {
        guard
            let output = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: Double(VoiceMeter.sampleRate), channels: 1,
                interleaved: false),
            let converter = AVAudioConverter(from: format, to: output)
        else { return nil }
        self.output = output
        self.converter = converter
        ratio = output.sampleRate / format.sampleRate
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> [Float] {
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return [] }
        var given = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if given {
                status.pointee = .noDataNow
                return nil
            }
            given = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let channel = out.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: channel, count: Int(out.frameLength)))
    }
}

public enum AudioFile {
    public static func samples(from url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        guard file.length > 0,
            let buffer = AVAudioPCMBuffer(
                pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
            let resampler = Resampler(from: file.processingFormat)
        else { return [] }
        try file.read(into: buffer)
        return resampler.convert(buffer)
    }
}
