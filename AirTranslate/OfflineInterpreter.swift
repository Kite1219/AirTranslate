import AVFoundation
import SwiftUI
import Translation

/// Before iOS 26 SwiftUI owns the lifetime of Apple's translation session.
/// Keep the host mounted throughout the session, even when the scene is inactive.
struct OfflineHost: View {
    let run: OfflineInterpreter

    var body: some View {
        let toVietnamese = run.options.language == .vietnamese
        Color.clear.frame(width: 0, height: 0)
            .translationTask(source: toVietnamese ? OfflinePair.english : OfflinePair.vietnamese,
                             target: toVietnamese ? OfflinePair.vietnamese : OfflinePair.english) { translator in
                await run.translate(using: translator)
            }
    }
}

private actor Decoder {
    private var model: SpeechFrontEnd?

    func prepare(_ options: TranslationOptions, source: EnglishEngine.Source) throws {
        model = try SpeechFrontEnd(options: options, source: source)
    }

    func filter(_ bytes: Data, discontinuity: Bool) throws -> [Float] {
        guard let model else { throw StreamFailure.models }
        if discontinuity { model.resetAfterGap() }
        return try model.inputForApple(bytes)
    }

    func process(_ bytes: Data, discontinuity: Bool) throws -> RecognitionUpdate {
        guard let model else { throw StreamFailure.models }
        if discontinuity { model.resetAfterGap() }
        let parts = try model.accept(bytes)
        return RecognitionUpdate(clauses: parts, following: model.following)
    }
}

private actor Narrator {
    private var voice: VietnameseVoice?

    func prepare(_ speaker: VietnameseSpeaker) throws { voice = try VietnameseVoice(speaker: speaker) }

    func synthesize(_ text: String, multiplier: Float) -> [Float]? {
        voice?.synthesize(text, multiplier: multiplier)
    }
}

@MainActor
final class OfflineInterpreter: Identifiable {
    let options: TranslationOptions
    private let audio: AudioManager
    private let decoder = Decoder()
    private let narrator = Narrator()
    private var recognition: (any EnglishStream)?
    private var epoch = 0
    private var reserve = PlaybackReserve()
    private var generationStarted: ContinuousClock.Instant?
    private let systemVoice = AVSpeechSynthesizer()
    private var stopped = false
    private var speaking: Task<Void, Never>?
    private var translating: Task<Void, Never>?
    private var installedVoice: AVSpeechSynthesisVoice?
    private var pending = LiveClauses()
    private var translated = LiveClauses()
    private var catchUp = CatchUp()
    var onSkipped: (() -> Void)?
    // Signals coalesce, speech stays ordered. Array sizes are capped explicitly.
    private let input = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    private let output = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    var onCaption: ((String) -> Void)?
    var onFailure: ((StreamFailure) -> Void)?

    init(options: TranslationOptions, audio: AudioManager) {
        self.options = options
        self.audio = audio
    }

    func prepare() async throws {
        try CriticalTemperature.check(ProcessInfo.processInfo.thermalState)
        do { try await ModelPack.verify() } catch { throw StreamFailure.models }
        guard await OfflinePair.installed() else { throw StreamFailure.languagePack }
        try Task.checkCancellation()
        var source: EnglishEngine.Source = .compact
        if options.language == .vietnamese {
            let large = ModelPack.accuracyInstalled
            var apple = false
            if #available(iOS 26.0, *), options.english.engine == .automatic, !large,
               options.latency != .instant {
                apple = await NativeEnglish.installed()
            }
            source = options.english.engine.select(pacing: options.latency, largeInstalled: large, appleInstalled: apple)
            if source == .apple {
                guard #available(iOS 26.0, *) else { throw StreamFailure.englishModel }
                do { recognition = try await NativeEnglish(options: options) }
                catch { throw StreamFailure.englishModel }
            } else if source == .large {
                do { try await ModelPack.verify(in: ModelPack.accuracyFolder, packs: ModelPack.accurate) }
                catch { throw StreamFailure.accuracyPack }
            }
        }
        try Task.checkCancellation()
        try await decoder.prepare(options, source: source)
        try Task.checkCancellation()
        // Pin one voice for the entire session. Previously even a single
        // unfamiliar name could switch between Piper and Apple and back.
        let locale = options.language == .english ? "en-US" : "vi-VN"
        let speaker = options.english.voice
        if options.language == .english || speaker == .automatic {
            installedVoice = AVSpeechSynthesisVoice.speechVoices()
                .filter { $0.language == locale && !$0.voiceTraits.contains(.isPersonalVoice) }
                .max { $0.quality.rawValue < $1.quality.rawValue }
        }
        if installedVoice == nil {
            guard options.language == .vietnamese else { throw StreamFailure.voice }
            try await narrator.prepare(speaker)
        }
    }

    func start() async throws {
        if #available(iOS 26.0, *), let native = recognition as? NativeEnglish {
            do {
                try await native.start(latency: options.latency, receive: { [weak self] in self?.submit($0) },
                                       failed: { [weak self] in self?.onFailure?(.englishModel) })
            } catch { throw StreamFailure.englishModel }
        }
        try Task.checkCancellation()
        guard !stopped else { return }
        speaking = Task { await speak() }
        // Installed translation on iOS 26+ is independent of the SwiftUI
        // hierarchy, including when the app is backgrounded or the screen locks.
        if #available(iOS 26.0, *) {
            translating = Task {
                let toVietnamese = options.language == .vietnamese
                let session = Translation.TranslationSession(
                    installedSource: toVietnamese ? OfflinePair.english : OfflinePair.vietnamese,
                    target: toVietnamese ? OfflinePair.vietnamese : OfflinePair.english)
                await translate(using: session)
            }
        }
    }

    func accept(_ packet: Data, discontinuity: Bool) async throws {
        if discontinuity { epoch += 1; onSkipped?() }
        if let recognition {
            let clean = try await decoder.filter(packet, discontinuity: discontinuity)
            try recognition.append(clean)
        } else {
            let update = try await decoder.process(packet, discontinuity: discontinuity)
            submit(update)
        }
    }

    private func submit(_ update: RecognitionUpdate) {
        guard !stopped, !update.clauses.isEmpty else { return }
        for (index, clause) in update.clauses.enumerated() {
            let right = index + 1 < update.clauses.count ? update.clauses[index + 1] : update.following
            if pending.append(.init(text: clause, time: .now, following: right, epoch: epoch)) {
                epoch += 1
                onSkipped?()
            }
        }
        input.continuation.yield()
    }

    func translate(using translator: Translation.TranslationSession) async {
        let vietnamese = options.language == .vietnamese
        var context = InterpreterContext()
        var currentEpoch = 0
        var quality: Translation.TranslationSession?
        if #available(iOS 26.4, *), vietnamese, options.latency != .instant {
            let assets = LanguageAvailability(preferredStrategy: .highFidelity)
            if await assets.status(from: OfflinePair.english, to: OfflinePair.vietnamese) == .installed {
                quality = Translation.TranslationSession(installedSource: OfflinePair.english,
                    target: OfflinePair.vietnamese, preferredStrategy: .highFidelity)
            }
        }
        var slowUntil = ContinuousClock.now
        do {
            for await _ in input.stream {
                while !pending.isEmpty && !stopped {
                    let entry = pending.take(combine: true)
                    if currentEpoch != entry.epoch {
                        context = InterpreterContext()
                        currentEpoch = entry.epoch
                    }
                    let source = vietnamese ? InterpreterContext.prepare(entry.text) : entry.text
                    let began = ContinuousClock.now
                    let accurate = options.latency == .accuracy
                    let room = pending.count <= (accurate ? 1 : 0) && translated.count < (accurate ? 4 : 2)
                        && began >= slowUntil
                    let preferred = (accurate || room) ? (quality ?? translator) : translator
                    let window = context.request(source: source, following: entry.following,
                        time: entry.time, useContext: vietnamese && room && options.latency != .instant)
                    var candidate: String?
                    if let window, let result = try? await preferred.translate(window) {
                        candidate = context.extract(result.targetText, for: source)
                    }
                    guard !stopped, !Task.isCancelled else { return }
                    if candidate == nil {
                        let plain = (accurate || window == nil) ? preferred : translator
                        do { candidate = try await plain.translate(source).targetText }
                        catch {
                            guard !stopped, !Task.isCancelled else { return }
                            candidate = try await translator.translate(source).targetText
                        }
                    }
                    guard !stopped, !Task.isCancelled else { return }
                    if began.duration(to: .now) > .milliseconds(accurate ? 1600 : 850) {
                        slowUntil = ContinuousClock.now.advanced(by: .seconds(accurate ? 4 : 12))
                    }
                    let raw = (candidate ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let text = vietnamese ? InterpreterContext.address(raw, source: source, listener: options.english.listener) : raw
                    guard !text.isEmpty else { continue }
                    if source.contains(where: \.isLetter),
                       source.lowercased().filter(\.isLetter) == text.lowercased().filter(\.isLetter) {
                        continue
                    }
                    if options.captions { onCaption?(text) }
                    let speech = vietnamese ? InterpreterContext.spoken(text) : text
                    if translated.append(.init(text: speech, time: entry.time, epoch: entry.epoch)) { onSkipped?() }
                    output.continuation.yield()
                }
            }
            if !stopped { onFailure?(.interrupted) }
        } catch {
            if !stopped { onFailure?(error as? StreamFailure ?? .languagePack) }
        }
    }

    private func speak() async {
        do {
            for await _ in output.stream {
                while !translated.isEmpty && !stopped {
                    let rate = catchUp.multiplier(waiting: translated.count - 1, enabled: options.adaptive)
                    let text = translated.take(combine: translated.count >= 3).text
                    generationStarted = .now
                    if let installedVoice {
                        try await speakWithInstalledVoice(text, voice: installedVoice, multiplier: rate)
                    } else {
                        for phrase in InterpreterContext.breathGroups(text) {
                            try Task.checkCancellation()
                            generationStarted = .now
                            if let samples = await narrator.synthesize(phrase, multiplier: rate), !samples.isEmpty {
                                try await schedule(samples)
                            } else { onSkipped?() }
                        }
                    }
                }
            }
        } catch {
            if !stopped { onFailure?(error as? StreamFailure ?? .voice) }
        }
    }

    private func speakWithInstalledVoice(_ text: String, voice: AVSpeechSynthesisVoice,
                                         multiplier: Float) async throws {
        let request = AVSpeechUtterance(string: text)
        request.voice = voice
        request.rate = AVSpeechUtteranceDefaultSpeechRate * multiplier
        // Render a single bounded utterance into the private graph. iOS can
        // deliver hundreds of tiny callbacks faster than the player consumes them.
        let renderer = VoiceRenderer()
        systemVoice.write(request) { buffer in renderer.receive(buffer) }
        var hasAudio = false
        for try await block in renderer.pipe.stream {
            try await schedule(block)
            hasAudio = true
        }
        if !hasAudio && !stopped { onSkipped?() }
    }

    private func schedule(_ samples: [Float]) async throws {
        if let began = generationStarted {
            let delta = began.duration(to: .now).components
            reserve.observe(Double(delta.seconds) + Double(delta.attoseconds) * 1e-18)
            generationStarted = nil
        }
        let limit = reserve.seconds * Double(options.speed.playbackRate)
        for offset in stride(from: 0, to: samples.count, by: 2400) {
            while audio.bufferedSeconds > limit { try await Task.sleep(for: .milliseconds(40)) }
            try Task.checkCancellation()
            guard !stopped else { return }
            try audio.play(samples[offset..<min(samples.count, offset + 2400)])
        }
    }

    func stop() {
        stopped = true
        recognition?.stop()
        recognition = nil
        onCaption = nil
        onFailure = nil
        onSkipped = nil
        pending = LiveClauses()
        translated = LiveClauses()
        input.continuation.finish()
        output.continuation.finish()
        speaking?.cancel()
        translating?.cancel()
        systemVoice.stopSpeaking(at: .immediate)
    }
}

// Reblock variable-size speech callbacks by sample count. A burst of tiny
// buffers no longer exhausts a fixed callback count and ends interpretation.
private final class VoiceRenderer: @unchecked Sendable {
    let pipe = AsyncThrowingStream<[Float], Error>.makeStream(bufferingPolicy: .bufferingOldest(300))
    private let lock = NSLock()
    private var samples: [Float] = []
    private var finished = false

    func receive(_ buffer: AVAudioBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return }
        guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 1 else {
            if !samples.isEmpty { pipe.continuation.yield(samples) }
            finished = true
            pipe.continuation.finish()
            return
        }
        guard let block = SpeechSamples.render(pcm) else {
            finished = true
            pipe.continuation.finish(throwing: StreamFailure.voice)
            return
        }
        samples.append(contentsOf: block)
        while samples.count >= 2400 {
            if case .dropped = pipe.continuation.yield(Array(samples.prefix(2400))) {
                finished = true
                pipe.continuation.finish()
                return
            }
            samples.removeFirst(2400)
        }
    }
}

enum SpeechSamples {
    static func render(_ buffer: AVAudioPCMBuffer) -> [Float]? {
        let count = Int(buffer.frameLength)
        if let channel = buffer.floatChannelData?[0] {
            return resample(UnsafeBufferPointer(start: channel, count: count), rate: buffer.format.sampleRate)
        }
        if let channel = buffer.int16ChannelData?[0] {
            let floats = (0..<count).map { Float(channel[$0]) / 32768 }
            return floats.withUnsafeBufferPointer { resample($0, rate: buffer.format.sampleRate) }
        }
        return nil
    }

    /// The Piper voice produces 22.05 kHz mono. Convert before touching the
    /// audio graph, so both speech engines can use the same 24 kHz player.
    static func resample(_ samples: UnsafeBufferPointer<Float>, rate: Double) -> [Float] {
        guard !samples.isEmpty, rate > 0 else { return [] }
        let scale = rate / Double(PCM.rate)
        if scale == 1 { return Array(samples) }
        let count = Int((Double(samples.count) / scale).rounded())
        var result = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let position = Double(i) * scale
            let lo = min(Int(position), samples.count - 1)
            let hi = min(lo + 1, samples.count - 1)
            result[i] = samples[lo] + (samples[hi] - samples[lo]) * Float(position - Double(lo))
        }
        return result
    }
}
