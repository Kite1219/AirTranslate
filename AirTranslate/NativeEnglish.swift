@preconcurrency import AVFoundation
import Speech

/// Apple SpeechTranscriber operates on installed assets. This path never
/// uses the network-capable SFSpeechRecognizer or requests assets at Start.
@MainActor
protocol EnglishStream: AnyObject {
    func append(_ samples: [Float]) throws
    func stop()
}

@available(iOS 26.0, *)
@MainActor
final class NativeEnglish: EnglishStream {
    private let analyzer: SpeechAnalyzer
    private let transcriber: SpeechTranscriber
    private let format: AVAudioFormat
    private let converter: AVAudioConverter
    private let input = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(96))
    private var results: Task<Void, Never>?
    private var stopped = false

    static func module() async -> SpeechTranscriber? {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US"))
        else { return nil }
        return SpeechTranscriber(locale: locale, preset: .timeIndexedProgressiveTranscription)
    }

    static func install() async throws {
        guard let module = await module() else { throw StreamFailure.englishModel }
        if let transfer = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            try await transfer.downloadAndInstall()
        }
        guard await AssetInventory.status(forModules: [module]) == .installed else {
            throw StreamFailure.englishModel
        }
    }

    static func installed() async -> Bool {
        guard let module = await module() else { return false }
        return await AssetInventory.status(forModules: [module]) == .installed
    }

    init(options: TranslationOptions) async throws {
        guard let module = await Self.module(),
              await AssetInventory.status(forModules: [module]) == .installed,
              let source = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1),
              let best = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module], considering: source),
              let converter = AVAudioConverter(from: source, to: best) else { throw StreamFailure.englishModel }
        self.format = best
        self.converter = converter
        transcriber = module
        analyzer = SpeechAnalyzer(modules: [module])
        let context = AnalysisContext()
        context.contextualStrings[.general] = options.english.hints
        try await analyzer.setContext(context)
        try await analyzer.prepareToAnalyze(in: best)
    }

    func start(latency: Latency, receive: @escaping (RecognitionUpdate) -> Void,
               failed: @escaping () -> Void) async throws {
        let module = transcriber
        results = Task { [weak self] in
            var buffer = ClauseBuffer(latency: latency)
            var end: Double = -1
            do {
                for try await result in module.results {
                    guard self?.stopped == false, !Task.isCancelled else { return }
                    let through = result.range.end.seconds
                    guard through.isFinite, through > end else { continue }
                    let text = String(result.text.characters)
                    let parts = buffer.observe(text, seconds: result.range.duration.seconds, final: result.isFinal)
                    if result.isFinal { end = through }
                    if !parts.isEmpty { receive(RecognitionUpdate(clauses: parts, following: buffer.following)) }
                }
            } catch { /* Surface early termination below, unless Stop initiated it. */ }
            if self?.stopped == false, !Task.isCancelled { failed() }
        }
        do { try await analyzer.start(inputSequence: input.stream) }
        catch { stop(); throw error }
    }

    func append(_ samples: [Float]) throws {
        guard !stopped, !samples.isEmpty else { return }
        let count = AVAudioFrameCount(samples.count)
        guard let raw = AVAudioPCMBuffer(pcmFormat: converter.inputFormat, frameCapacity: count),
              let channel = raw.floatChannelData?[0] else { throw StreamFailure.microphone }
        raw.frameLength = count
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        let capacity = AVAudioFrameCount(ceil(Double(count) * format.sampleRate / 16000)) + 128
        guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
            throw StreamFailure.microphone
        }
        // The converter pulls this buffer synchronously during convert().
        // Only the finished output is handed to the analyzer.
        var sent = false
        var error: NSError?
        let status = converter.convert(to: converted, error: &error) { _, flag in
            if sent { flag.pointee = .noDataNow; return nil }
            sent = true
            flag.pointee = .haveData
            return raw
        }
        guard status != .error, error == nil else { throw StreamFailure.microphone }
        if converted.frameLength > 0 {
            if case .terminated = input.continuation.yield(AnalyzerInput(buffer: converted)) {
                throw StreamFailure.englishModel
            }
        }
    }

    func stop() {
        stopped = true
        results?.cancel()
        input.continuation.finish()
        Task { [analyzer] in await analyzer.cancelAndFinishNow() }
    }
}
