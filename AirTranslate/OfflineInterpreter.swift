import AVFoundation
import SwiftUI
import Translation

/// SwiftUI owns the lifetime of Apple's translation session. Never retain it
/// outside this task or share it with a different target language.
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

    func prepare(_ options: TranslationOptions) throws {
        model = try SpeechFrontEnd(options: options)
    }

    func process(_ bytes: Data) throws -> [String] {
        guard let model else { throw StreamFailure.models }
        return try model.accept(bytes)
    }
}

private actor Narrator {
    private var voice: VietnameseVoice?

    func prepare() { voice = try? VietnameseVoice() }

    func synthesize(_ text: String, speed: Speed) -> [Float]? {
        voice?.synthesize(text, speed: speed)
    }
}

@MainActor
final class OfflineInterpreter: Identifiable {
    let options: TranslationOptions
    private let audio: AudioManager
    private let decoder = Decoder()
    private let narrator = Narrator()
    private let systemVoice = AVSpeechSynthesizer()
    private var stopped = false
    private var speaking: Task<Void, Never>?
    private var pacing: Task<Void, Never>?
    private var pending = [String]()
    private var translated = [String]()
    private var unscheduled = 0.0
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
        do { try await ModelPack.verify() } catch { throw StreamFailure.models }
        guard await OfflinePair.installed() else { throw StreamFailure.languagePack }
        try Task.checkCancellation()
        try await decoder.prepare(options)
        try Task.checkCancellation()
        if options.language == .vietnamese { await narrator.prepare() }
    }

    func start() {
        speaking = Task { await speak() }
        if options.adaptive {
            pacing = Task {
                while !Task.isCancelled {
                    audio.pace(waiting: pending.count + translated.count, remaining: unscheduled)
                    do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                }
            }
        }
    }

    func accept(_ packet: Data) async throws {
        let clauses = try await decoder.process(packet)
        guard !stopped, !clauses.isEmpty else { return }
        guard pending.count + clauses.count <= 6 else { throw StreamFailure.overloaded }
        pending.append(contentsOf: clauses)
        input.continuation.yield()
    }

    func translate(using translator: Translation.TranslationSession) async {
        do {
            for await _ in input.stream {
                while !pending.isEmpty && !stopped {
                    // Combine adjacent short fragments when busy. Preserve every
                    // word and never prepend a sentence already spoken.
                    var source = pending.removeFirst()
                    if let next = pending.first, source.count + next.count < 95 {
                        source += " " + pending.removeFirst()
                    }
                    let result = try await translator.translate(source)
                    guard !stopped, !Task.isCancelled else { return }
                    let text = result.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { throw StreamFailure.languagePack }
                    if options.captions { onCaption?(text) }
                    if source.contains(where: \.isLetter),
                       source.lowercased().filter(\.isLetter) == text.lowercased().filter(\.isLetter) {
                        continue
                    }
                    guard translated.count < 5 else { throw StreamFailure.overloaded }
                    translated.append(text)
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
                    var text = translated.removeFirst()
                    if options.adaptive, translated.count >= 2, let next = translated.first,
                       text.count + next.count <= 115 {
                        text += " " + translated.removeFirst()
                    }
                    if options.language == .vietnamese,
                       let samples = await narrator.synthesize(text, speed: options.speed), !samples.isEmpty {
                        try await schedule(samples)
                    } else {
                        try await speakWithInstalledVoice(text)
                    }
                }
            }
        } catch {
            if !stopped { onFailure?(error as? StreamFailure ?? .voice) }
        }
    }

    private func speakWithInstalledVoice(_ text: String) async throws {
        let locale = options.language == .english ? "en-US" : "vi-VN"
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == locale }
        guard let voice = voices.max(by: { $0.quality.rawValue < $1.quality.rawValue })
        else { throw StreamFailure.voice }
        let request = AVSpeechUtterance(string: text)
        request.voice = voice
        request.rate = options.speed == .slow ? 0.43 : (options.speed == .fast ? 0.56 : 0.5)
        // Render to PCM only. Never call speak(), which would bypass route checks.
        let pipe = AsyncThrowingStream<[Float], Error>.makeStream(bufferingPolicy: .bufferingOldest(192))
        systemVoice.write(request) { buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 1 else {
                pipe.continuation.finish()
                return
            }
            guard let samples = SpeechSamples.render(pcm) else {
                pipe.continuation.finish(throwing: StreamFailure.voice)
                return
            }
            if case .dropped = pipe.continuation.yield(samples) {
                pipe.continuation.finish(throwing: StreamFailure.overloaded)
            }
        }
        var hasAudio = false
        for try await block in pipe.stream {
            try await schedule(block)
            hasAudio = true
        }
        guard hasAudio else { throw StreamFailure.voice }
    }

    private func schedule(_ samples: [Float]) async throws {
        defer { unscheduled = 0 }
        for offset in stride(from: 0, to: samples.count, by: 2400) {
            unscheduled = Double(samples.count - offset) / Double(PCM.rate)
            while audio.bufferedSeconds > 1.6 { try await Task.sleep(for: .milliseconds(40)) }
            try Task.checkCancellation()
            guard !stopped else { return }
            try audio.play(samples[offset..<min(samples.count, offset + 2400)])
        }
    }

    func stop() {
        stopped = true
        onCaption = nil
        onFailure = nil
        pending.removeAll()
        translated.removeAll()
        input.continuation.finish()
        output.continuation.finish()
        speaking?.cancel()
        pacing?.cancel()
        systemVoice.stopSpeaking(at: .immediate)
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
