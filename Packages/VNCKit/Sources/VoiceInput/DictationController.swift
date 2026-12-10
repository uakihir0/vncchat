import AVFoundation
import Foundation
import Observation
import OSLog
import Speech

private let log = Logger(subsystem: "io.github.uakihir0.vncchat", category: "dictation")

/// Errors shown to the user when dictation can't start.
public enum DictationError: Error, LocalizedError, Equatable {
    case microphoneDenied
    case unsupportedLanguage(String)
    case noMicrophone
    case modelUnavailable
    case simulator
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .microphoneDenied: "Microphone access is off. Allow it in Settings to dictate."
        case .unsupportedLanguage(let name): "Dictation isn't available for \(name) on this device."
        case .noMicrophone: "No microphone is available."
        case .modelUnavailable: "The speech model for this language isn't available on this device yet. Check your connection and try again."
        case .simulator: "Dictation isn't available in the Simulator. Try it on an iPhone, iPad or Mac."
        case .failed(let reason): reason
        }
    }
}

/// On-device dictation with `SpeechAnalyzer` + `DictationTranscriber` (iOS / macOS 26+).
///
/// Audio never leaves the device. The language model for the current locale is downloaded
/// on first use.
@MainActor
@Observable
public final class DictationController {
    public enum State: Equatable {
        case idle
        /// Requesting permission or downloading the language model.
        case preparing(String)
        case listening
        case finishing
    }

    public private(set) var state = State.idle
    public private(set) var transcript = Transcript()
    /// Input level 0...1 for a live meter.
    public private(set) var level: Float = 0
    public private(set) var lastError: DictationError?
    /// Stops automatically after this much silence once something was said.
    public var silenceTimeout: Duration = .seconds(2.5)
    /// Called when dictation stops on its own (silence) with the final transcript.
    public var onAutoStop: ((Transcript) -> Void)?
    /// Called whenever the transcript changes, for live display.
    public var onUpdate: ((Transcript) -> Void)?

    private var analyzer: SpeechAnalyzer?
    private var inputContinuation: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var silenceTask: Task<Void, Never>?
    private var lastActivity = ContinuousClock.now
    private let engine = AVAudioEngine()

    public init() {}

    public var isActive: Bool {
        switch state {
        case .idle: false
        default: true
        }
    }

    // MARK: Control

    /// Identifies the current dictation; work from an older one (late results, a start that
    /// resumes after being stopped) is ignored.
    private var generation = 0
    /// Gives up when nothing is said for this long.
    public var noSpeechTimeout: Duration = .seconds(15)
    /// Called when dictation fails after it started listening.
    public var onFailure: ((DictationError) -> Void)?

    /// Starts listening with the best supported locale for `preferred`.
    public func start(locale preferred: Locale = .current) async {
        guard state == .idle else { return }
        generation += 1
        let session = generation
        lastError = nil
        transcript = Transcript()
        guard !Self.isSimulator else {
            // SpeechAnalyzer has no live audio formats in the iOS Simulator.
            fail(.simulator)
            return
        }
        state = .preparing("Getting ready…")
        /// Whether this start was stopped or replaced while it was waiting.
        func superseded() -> Bool { generation != session }
        do {
            guard await Self.requestMicrophoneAccess() else { throw DictationError.microphoneDenied }
            guard !superseded() else { return }
            guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: preferred) else {
                throw DictationError.unsupportedLanguage(preferred.localizedString(forIdentifier: preferred.identifier) ?? preferred.identifier)
            }
            let transcriber = DictationTranscriber(locale: locale, preset: .progressiveShortDictation)
            try await Self.ensureModel(for: transcriber, locale: locale) { [weak self] message in
                guard let self, !superseded() else { return }
                self.state = .preparing(message)
            }
            guard !superseded() else { return }
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            let converter = try await AnalyzerInputConverter.converter(compatibleWith: [transcriber])
            guard !superseded() else { return }
            self.analyzer = analyzer
            let (inputs, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
            inputContinuation = continuation

            resultsTask = Task { [weak self] in
                do {
                    for try await result in transcriber.results {
                        guard let self, self.generation == session else { return }
                        self.receive(String(result.text.characters), isFinal: result.isFinal)
                    }
                } catch is CancellationError {
                } catch {
                    guard let self, self.generation == session else { return }
                    self.fail(.failed(error.localizedDescription))
                }
            }
            try await analyzer.start(inputSequence: inputs)
            guard !superseded() else {
                await analyzer.cancelAndFinishNow()
                return
            }
            try startAudio(converter: converter, continuation: continuation)
            state = .listening
            lastActivity = .now
            listeningSince = .now
            startSilenceWatch(session: session)
        } catch {
            guard !superseded() else { return }
            fail((error as? DictationError) ?? .failed(error.localizedDescription))
        }
    }

    /// Stops listening and returns the final transcript.
    @discardableResult
    public func stop() async -> Transcript {
        if case .preparing = state {
            // Nothing heard yet: abandon the pending start.
            cancel()
            return transcript
        }
        guard state == .listening else { return transcript }
        let session = generation
        state = .finishing
        silenceTask?.cancel()
        stopAudio()
        inputContinuation?.finish()
        inputContinuation = nil
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        await resultsTask?.value
        guard generation == session else { return transcript }
        generation += 1
        cleanUp()
        return transcript
    }

    /// Stops immediately and discards what was heard. Takes effect synchronously: no callback
    /// from the cancelled dictation fires afterwards.
    public func cancel() {
        guard isActive else { return }
        generation += 1
        silenceTask?.cancel()
        stopAudio()
        inputContinuation?.finish()
        inputContinuation = nil
        resultsTask?.cancel()
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
        transcript = Transcript()
        cleanUp()
    }

    private func receive(_ text: String, isFinal: Bool) {
        transcript.apply(text, isFinal: isFinal)
        lastActivity = .now
        onUpdate?(transcript)
    }

    private func fail(_ error: DictationError) {
        let wasListening = state == .listening || error == .simulator
        lastError = error
        generation += 1
        silenceTask?.cancel()
        stopAudio()
        inputContinuation?.finish()
        inputContinuation = nil
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
        cleanUp()
        if wasListening { onFailure?(error) }
    }

    private func cleanUp() {
        analyzer = nil
        resultsTask = nil
        level = 0
        state = .idle
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    private var listeningSince = ContinuousClock.now

    private func startSilenceWatch(session: Int) {
        silenceTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, self.generation == session, self.state == .listening else { return }
                let now = ContinuousClock.now
                if self.transcript.isEmpty {
                    // Don't keep the microphone open forever when nothing is said.
                    if now - self.listeningSince > self.noSpeechTimeout {
                        self.cancel()
                        return
                    }
                } else if now - self.lastActivity > self.silenceTimeout {
                    let final = await self.stop()
                    self.onAutoStop?(final)
                    return
                }
            }
        }
    }

    // MARK: Audio

    private func startAudio(converter: AnalyzerInputConverter, continuation: AsyncStream<AnalyzerInput>.Continuation) throws {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: [.duckOthers])
        try session.setActive(true, options: .notifyOthersOnDeactivation)
        #endif
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw DictationError.noMicrophone }
        let pipeline = AudioPipeline(converter: converter, continuation: continuation) { [weak self] level in
            Task { @MainActor in self?.level = level }
        }
        try input.installAudioTap(onBus: 0, bufferSize: 2048, format: format) { buffer, time in
            pipeline.process(AVAudioPCMBuffer(copying: buffer), at: time)
        }
        engine.prepare()
        try engine.start()
    }

    private func stopAudio() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
    }

    /// Makes sure the on-device model for `locale` is installed, downloading it when needed.
    static func ensureModel(for transcriber: DictationTranscriber, locale: Locale,
                            progress: (String) -> Void = { _ in }) async throws {
        // Reserving the locale keeps its model available to this app.
        _ = try? await AssetInventory.reserve(locale: locale)
        var status = await AssetInventory.status(forModules: [transcriber])
        log.notice("speech model status for \(locale.identifier, privacy: .public): \(String(describing: status), privacy: .public)")
        if status == .unsupported { throw DictationError.unsupportedLanguage(locale.identifier) }
        if status != .installed {
            progress("Downloading the speech model…")
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                try await request.downloadAndInstall()
            }
            status = await AssetInventory.status(forModules: [transcriber])
            log.notice("speech model status after install: \(String(describing: status), privacy: .public)")
        }
        guard status == .installed else { throw DictationError.modelUnavailable }
    }

    static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }

    private static func requestMicrophoneAccess() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    // MARK: Files (tests, imports)

    /// Runs a file through the same path as live dictation (buffers → `AnalyzerInputConverter`
    /// → streaming `SpeechAnalyzer` with volatile results), so it can be tested without a microphone.
    static func transcribeStreaming(fileURL: URL, locale preferred: Locale) async throws -> String {
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: preferred) else {
            throw DictationError.unsupportedLanguage(preferred.identifier)
        }
        let transcriber = DictationTranscriber(locale: locale, preset: .progressiveShortDictation)
        try await ensureModel(for: transcriber, locale: locale)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let converter = try await AnalyzerInputConverter.converter(compatibleWith: [transcriber])
        let (inputs, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
        let collector = Task {
            var transcript = Transcript()
            for try await result in transcriber.results {
                transcript.apply(String(result.text.characters), isFinal: result.isFinal)
            }
            return transcript.text
        }
        try await analyzer.start(inputSequence: inputs)
        let file = try AVAudioFile(forReading: fileURL)
        let format = file.processingFormat
        while file.framePosition < file.length {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2048) else { break }
            try file.read(into: buffer)
            if buffer.frameLength == 0 { break }
            for input in try converter.convert(buffer, at: nil) { continuation.yield(input) }
        }
        for input in try converter.flush() { continuation.yield(input) }
        continuation.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        return try await collector.value
    }

    /// Transcribes an audio file completely; used by tests.
    public static func transcribe(fileURL: URL, locale preferred: Locale) async throws -> String {
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: preferred) else {
            throw DictationError.unsupportedLanguage(preferred.identifier)
        }
        let transcriber = DictationTranscriber(locale: locale, preset: .shortDictation)
        try await ensureModel(for: transcriber, locale: locale)
        let collector = Task {
            var transcript = Transcript()
            for try await result in transcriber.results {
                transcript.apply(String(result.text.characters), isFinal: result.isFinal)
            }
            return transcript.text
        }
        let file = try AVAudioFile(forReading: fileURL)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        if let end = try await analyzer.analyzeSequence(from: file) {
            try await analyzer.finalizeAndFinish(through: end)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        return try await collector.value
    }
}

/// Runs on the audio thread: converts microphone buffers for the analyzer and measures the level.
private final class AudioPipeline: @unchecked Sendable {
    private let converter: AnalyzerInputConverter
    private let continuation: AsyncStream<AnalyzerInput>.Continuation
    private let onLevel: @Sendable (Float) -> Void
    private var lastLevelReport = Date.distantPast

    init(converter: AnalyzerInputConverter, continuation: AsyncStream<AnalyzerInput>.Continuation,
         onLevel: @escaping @Sendable (Float) -> Void) {
        self.converter = converter
        self.continuation = continuation
        self.onLevel = onLevel
    }

    func process(_ buffer: AVAudioPCMBuffer, at time: AVAudioTime) {
        if let inputs = try? converter.convert(buffer, at: time) {
            inputs.forEach { continuation.yield($0) }
        }
        let now = Date()
        guard now.timeIntervalSince(lastLevelReport) > 0.08, let samples = buffer.floatChannelData?[0] else { return }
        lastLevelReport = now
        var sum: Float = 0
        let count = Int(buffer.frameLength)
        for i in 0..<count { sum += samples[i] * samples[i] }
        let rms = count > 0 ? sqrt(sum / Float(count)) : 0
        // Map roughly -50 dB...0 dB to 0...1.
        let db = 20 * log10(max(rms, 0.000_01))
        onLevel(max(0, min(1, (db + 50) / 50)))
    }
}
