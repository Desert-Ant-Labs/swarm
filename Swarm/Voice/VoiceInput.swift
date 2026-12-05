import AVFoundation
import Observation
import Voz

/// On-device live dictation with Voz, one per mic button; the model is shared and kept until memory runs low.
/// Each update hands the whole transcript so far to `onTranscript`, so revised words change in place.
@Observable @MainActor
final class VoiceInput {
    enum Phase: Equatable {
        case idle
        /// The one-time model download, from 0 to 1.
        case downloading(Double)
        case preparing
        case listening
        /// The mic is off and the last pass is producing final words.
        case finishing
    }

    enum Problem: Equatable {
        case microphoneDenied
        case noMicrophone
        case offline
        case failed
    }

    private(set) var phase = Phase.idle
    /// The mic's smoothed loudness, from 0 to 1.
    private(set) var level: Double = 0
    var problem: Problem?

    var isListening: Bool { phase == .listening }

    /// What the input shows while it's empty: the download, the wait, then that it hears you.
    var status: String? {
        switch phase {
        case .downloading(let fraction): "Downloading Voz, \(Int(fraction * 100))%"
        case .preparing: "Getting Voz ready"
        case .listening: "Listening"
        case .idle, .finishing: nil
        }
    }

    private var onTranscript: ((String) -> Void)?
    private var engine: AVAudioEngine?
    private var transcriber: LiveTranscriber?
    private var feed: AsyncStream<[Float]>.Continuation?
    private var levels: AsyncStream<Double>.Continuation?
    private var sampleRate: Double = 48_000
    private var tasks: [Task<Void, Never>] = []
    private var setup: Task<Void, Never>?
    private var observers: [any NSObjectProtocol] = []
    /// Which tap a late callback belongs to, so a canceled one can't move the button.
    private var attempt = 0

    // MARK: - Control

    /// Starts, stops, or cancels a download; while finishing, ends that pass and starts listening again.
    func toggle(onTranscript: @escaping (String) -> Void) {
        switch phase {
        case .idle: start(onTranscript: onTranscript)
        case .listening: stop()
        case .downloading, .preparing: cancel()
        case .finishing:
            teardown()
            start(onTranscript: onTranscript)
        }
    }

    func start(onTranscript: @escaping (String) -> Void) {
        guard phase == .idle else { return }
        problem = nil
        self.onTranscript = onTranscript
        phase = .preparing
        attempt += 1
        let current = attempt
        setup = Task { await prepareAndListen(attempt: current) }
    }

    /// Stops the mic; the final pass still delivers the last words, with a 3s timeout so the button can't get stuck.
    func stop() {
        switch phase {
        case .listening:
            phase = .finishing
            stopMicrophone()
            feed?.finish()
            feed = nil
            let current = attempt
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(3))
                guard let self, self.attempt == current, self.phase == .finishing else { return }
                self.teardown()
            }
        case .downloading, .preparing:
            cancel()
        default:
            break
        }
    }

    /// Ends dictation at once, without the final pass, so no words land after a send.
    func discard() {
        switch phase {
        case .idle: break
        case .downloading, .preparing: cancel()
        case .listening, .finishing:
            attempt += 1
            teardown()
        }
    }

    private func cancel() {
        setup?.cancel()
        setup = nil
        attempt += 1
        onTranscript = nil
        phase = .idle
    }

    // MARK: - Getting ready

    private func prepareAndListen(attempt current: Int) async {
        guard await microphoneAllowed() else {
            guard attempt == current else { return }
            problem = .microphoneDenied
            phase = .idle
            return
        }
        do {
            let voz = try await Self.loadModel { [weak self] fraction in
                guard let self, self.attempt == current else { return }
                self.phase = .downloading(fraction)
            } preparing: { [weak self] in
                guard let self, self.attempt == current else { return }
                self.phase = .preparing
            }
            guard attempt == current, !Task.isCancelled else { return }
            try await listen(with: voz)
        } catch _ where attempt != current || Task.isCancelled {
            return
        } catch VoiceError.noInput {
            teardown()
            problem = .noMicrophone
        } catch {
            teardown()
            problem = Self.isOffline(error) ? .offline : .failed
        }
        setup = nil
    }

    private func microphoneAllowed() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: true
        case .denied: false
        default: await AVAudioApplication.requestRecordPermission()
        }
    }

    // MARK: - Listening

    /// Activates the audio session on a serial background queue, since it can block and a quick stop-then-start must stay in order.
    private func listen(with voz: Voz) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            Self.sessionQueue.async {
                #if os(iOS)
                do {
                    let session = AVAudioSession.sharedInstance()
                    try session.setCategory(.record, mode: .default)
                    try session.setAllowHapticsAndSystemSoundsDuringRecording(true)
                    try session.setActive(true)
                    done.resume()
                } catch {
                    done.resume(throwing: error)
                }
                #else
                done.resume()
                #endif
            }
        }
        guard phase != .idle, !Task.isCancelled else {
            Self.deactivateSession()
            return
        }

        let transcriber = voz.liveTranscriber(configuration: Self.configuration)
        self.transcriber = transcriber
        let (chunks, feed) = AsyncStream.makeStream(of: [Float].self)
        let (levelStream, levels) = AsyncStream.makeStream(of: Double.self,
                                                           bufferingPolicy: .bufferingNewest(1))
        self.feed = feed
        self.levels = levels

        let engine = AVAudioEngine()
        self.engine = engine
        try startEngine()

        tasks = [
            Task.detached { [sampleRate] in
                for await chunk in chunks {
                    await transcriber.append(chunk, sampleRate: sampleRate)
                }
                await transcriber.finish()
            },
            Task { [weak self] in
                for await update in transcriber.updates {
                    self?.onTranscript?(Self.join(update.committedWords + update.tentativeWords))
                }
                self?.finished()
            },
            Task { [weak self] in
                for await value in levelStream {
                    guard let self, self.phase == .listening else { continue }
                    self.level = self.level * 0.5 + value * 0.5
                }
            },
        ]
        observeSession()
        phase = .listening
    }

    private func startEngine() throws {
        guard let engine, let feed, let levels else { return }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw VoiceError.noInput }
        sampleRate = format.sampleRate
        input.installTap(onBus: 0, bufferSize: 2048, format: format,
                         block: Self.tap(feed: feed, levels: levels))
        engine.prepare()
        try engine.start()
    }

    /// Runs on Core Audio's real-time thread, so it must not inherit the main actor.
    /// Maps -50 to -15 dBFS, where speech sits on the built-in mic, to a 0 to 1 level.
    private nonisolated static func tap(
        feed: AsyncStream<[Float]>.Continuation,
        levels: AsyncStream<Double>.Continuation
    ) -> AVAudioNodeTapBlock {
        { buffer, _ in
            guard let channel = buffer.floatChannelData?[0] else { return }
            let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
            guard !samples.isEmpty else { return }
            feed.yield(samples)
            var power: Float = 0
            for s in samples { power += s * s }
            let db = 10 * log10(max(power / Float(samples.count), 1e-10))
            levels.yield(Double(min(1, max(0, (db + 50) / 35))))
        }
    }

    private func stopMicrophone() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        levels?.finish()
        levels = nil
        level = 0
        Self.deactivateSession()
    }

    private nonisolated static let sessionQueue = DispatchQueue(label: AppConfig.appID + ".voice.session")

    private nonisolated static func deactivateSession() {
        #if os(iOS)
        sessionQueue.async {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        #endif
    }

    private func finished() {
        teardown()
    }

    private func teardown() {
        stopMicrophone()
        feed?.finish()
        feed = nil
        levels?.finish()
        levels = nil
        level = 0
        tasks.forEach { $0.cancel() }
        tasks = []
        transcriber = nil
        onTranscript = nil
        phase = .idle
    }

    /// Restarts the engine on a route change, and stops when the app leaves the foreground or on interruptions such as a call or Siri.
    private func observeSession() {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil,
                               queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.restartEngine() }
            },
            center.addObserver(forName: Platform.leftForeground, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.stop() }
            },
        ]
        #if os(iOS)
        observers += [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil,
                               queue: .main) { [weak self] note in
                let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                guard type == AVAudioSession.InterruptionType.began.rawValue else { return }
                MainActor.assumeIsolated { self?.stop() }
            },
            center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification,
                               object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.stop() }
            },
        ]
        #endif
    }

    private func restartEngine() {
        guard phase == .listening, let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        do { try startEngine() } catch { stop() }
    }

    // MARK: - The model

    private static var shared: Voz?
    private static var loading: Task<Voz, Error>?
    private static var memoryObserver: (any NSObjectProtocol)?

    /// Snappier tentative words than the default, since dictation is short.
    private static var configuration: Voz.LiveConfiguration {
        var configuration = Voz.LiveConfiguration()
        configuration.updateInterval = 0.6
        return configuration
    }

    private static func loadModel(
        progress: @escaping @MainActor @Sendable (Double) -> Void,
        preparing: @escaping () -> Void
    ) async throws -> Voz {
        if let shared { return shared }
        if !Voz.isDownloaded() {
            progress(0)
            try await Voz.download { report in
                let fraction = report.fraction
                Task { @MainActor in progress(fraction) }
            }
            try Task.checkCancellation()
        }
        preparing()
        let task = loading ?? Task { try await Voz() }
        loading = task
        defer { loading = nil }
        let voz = try await task.value
        shared = voz
        if memoryObserver == nil, let memoryWarning = Platform.memoryWarning {
            memoryObserver = NotificationCenter.default.addObserver(
                forName: memoryWarning, object: nil, queue: .main
            ) { _ in
                MainActor.assumeIsolated { shared = nil }
            }
        }
        return voz
    }

    private static func isOffline(_ error: Error) -> Bool {
        if let error = error as? URLError {
            return [.notConnectedToInternet, .networkConnectionLost, .timedOut,
                    .cannotFindHost, .cannotConnectToHost, .dataNotAllowed,
                    .internationalRoamingOff].contains(error.code)
        }
        return (error as NSError).domain == NSURLErrorDomain
    }

    private static func join(_ words: [Word]) -> String {
        words.map { $0.text.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

enum VoiceError: Error {
    case noInput
}
