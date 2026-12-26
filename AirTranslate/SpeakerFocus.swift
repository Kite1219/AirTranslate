import Foundation
import SherpaOnnxC

/// A short-lived guide for overlapping speech, owned by the decoder worker.
final class SpeakerFocus {
    private var extractor: OpaquePointer?
    private var vad: OpaquePointer?
    private var isolation: OpaquePointer?
    private let size = 16384
    private var pending = [Float]()
    private var separated = [Float]()
    private var primed = false
    private var candidates = [(audio: [Float], voice: [Float])]()
    private var target = [Float]()
    private var missed = 0
    private var age = 0
    private var overlap = OverlapConfirmation()
    init(folder: URL) throws {
        guard let root = Bundle.main.resourceURL?.appending(path: "SpeakerV2") else {
            throw StreamFailure.models
        }
        var config = SherpaOnnxOnlineSpeechDenoiserConfig()
        config.model.num_threads = 1
        isolation = root.appending(path: "enroll.onnx").path.withCString { enroll in
            root.appending(path: "chunk_int8.onnx").path.withCString { chunk in
                config.model.voxlock.enroll_model = enroll
                config.model.voxlock.chunk_model = chunk
                return SherpaOnnxCreateOnlineSpeechDenoiser(&config)
            }
        }
        guard isolation != nil else { throw StreamFailure.models }
        var options = SherpaOnnxSpeakerEmbeddingExtractorConfig()
        options.num_threads = 1
        extractor = root.appending(path: "speaker.onnx").path.withCString { file in
            options.model = file
            return SherpaOnnxCreateSpeakerEmbeddingExtractor(&options)
        }
        var gate = SherpaOnnxVadModelConfig()
        gate.num_threads = 1
        gate.sample_rate = 16000
        gate.silero_vad.threshold = 0.46
        gate.silero_vad.window_size = 512
        gate.silero_vad.min_speech_duration = 0.12
        gate.silero_vad.min_silence_duration = 0.28
        gate.silero_vad.max_speech_duration = 24
        vad = folder.appending(path: "silero.onnx").path.withCString { file in
            gate.silero_vad.model = file
            return SherpaOnnxCreateVoiceActivityDetector(&gate, 32)
        }
        guard vad != nil, extractor != nil else { throw StreamFailure.models }
    }

    deinit {
        if let isolation { SherpaOnnxDestroyOnlineSpeechDenoiser(isolation) }
        if let extractor { SherpaOnnxDestroySpeakerEmbeddingExtractor(extractor) }
        if let vad { SherpaOnnxDestroyVoiceActivityDetector(vad) }
    }

    func resetWindow() {
        pending.removeAll()
        candidates.removeAll()
        SherpaOnnxVoiceActivityDetectorReset(vad)
        forget()
    }

    private func forget() {
        target.removeAll()
        separated.removeAll(keepingCapacity: true)
        missed = 0
        age = 0
        overlap = OverlapConfirmation()
        primed = false
        SherpaOnnxOnlineSpeechDenoiserReset(isolation)
    }

    private func dot(_ a: [Float], _ b: [Float]) -> Float {
        zip(a, b).reduce(Float.zero) { $0 + $1.0 * $1.1 }
    }

    // The unseparated stream always drives voice changes. Never use a previous
    // speaker's extracted audio to decide whether somebody new is speaking.
    func process(_ samples: [Float]) throws -> [Float] {
        pending.append(contentsOf: samples)
        let lookahead = 384
        if !target.isEmpty {
            // Spread inference across four calls per decision. On a voice change
            // the unconsumed lookahead remains in pending for the next model.
            while separated.count < size, pending.count >= separated.count + 4096 + lookahead {
                let start = separated.count + (primed ? lookahead : 0)
                let end = separated.count + 4096 + lookahead
                let chunk = Array(pending[start..<end])
                guard let result = SherpaOnnxOnlineSpeechDenoiserRun(
                    isolation, chunk, Int32(chunk.count), 16000
                ) else { throw StreamFailure.models }
                defer { SherpaOnnxDestroyDenoisedAudio(result) }
                guard result.pointee.n == 4096, let data = result.pointee.samples else {
                    throw StreamFailure.models
                }
                let values = UnsafeBufferPointer(start: data, count: 4096)
                guard values.allSatisfy(\.isFinite) else { throw StreamFailure.models }
                separated.append(contentsOf: values)
                primed = true
            }
        }
        guard pending.count >= size + lookahead else { return [] }
        let block = Array(pending.prefix(size))
        pending.removeFirst(size)
        var voiced = 0
        block.withUnsafeBufferPointer { audio in
            for i in stride(from: 0, to: size, by: 512) {
                SherpaOnnxVoiceActivityDetectorAcceptWaveform(vad, audio.baseAddress!.advanced(by: i), 512)
                while SherpaOnnxVoiceActivityDetectorEmpty(vad) == 0 {
                    SherpaOnnxVoiceActivityDetectorPop(vad)
                }
                if SherpaOnnxVoiceActivityDetectorDetected(vad) != 0 { voiced += 1 }
            }
        }
        let voice = voiced >= 6 ? embedding(block) : nil
        let match = voice.map { dot($0, target) } ?? 0
        var mixed: [Float]?
        if !target.isEmpty {
            let proposed = match >= 0.10 ? emphasize(block) : nil
            if overlap.observe(proposed != nil) { mixed = proposed }
            separated.removeAll(keepingCapacity: true)
            age += 1
            missed = match >= 0.18 || mixed != nil ? 0 : missed + 1
            if missed >= 2 || age >= 12 { forget() }
        }

        // A quick reply is heard but can't replace the reference. Three
        // consistent windows allow a new speaker to guide overlap suppression.
        if voiced >= 14, let voice, mixed == nil, match < 0.18 {
            if candidates.contains(where: { dot(voice, $0.voice) < 0.22 }) { candidates.removeAll() }
            candidates.append((block, voice))
            if candidates.count == 3 {
                let audio = candidates.flatMap { $0.audio }
                candidates.removeAll()
                if let vector = embedding(audio) {
                    forget()
                    guard SherpaOnnxOnlineSpeechDenoiserSetVoiceSample(
                        isolation, audio, Int32(audio.count), 16000
                    ) == 0 else { throw StreamFailure.models }
                    target = vector
                }
            }
        } else {
            candidates.removeAll()
        }
        return mixed ?? block
    }

    // Only emphasize a verified voice when extraction actually differs from
    // the ordinary cleaned speech. Never mute an unmatched customer.
    private func emphasize(_ block: [Float]) -> [Float]? {
        let dry = dot(block, block)
        let wet = dot(separated, separated)
        guard dry > 0.000001, wet > dry * 0.04, wet < dry * 1.3225,
              dot(block, separated) < 0.94 * (dry * wet).squareRoot(),
              let voice = embedding(separated), dot(voice, target) >= 0.24 else { return nil }
        return ConversationMix.render(block, separated)
    }

    private func embedding(_ audio: [Float]) -> [Float]? {
        guard let stream = SherpaOnnxSpeakerEmbeddingExtractorCreateStream(extractor) else { return nil }
        defer { SherpaOnnxDestroyOnlineStream(stream) }
        SherpaOnnxOnlineStreamAcceptWaveform(stream, 16000, audio, Int32(audio.count))
        SherpaOnnxOnlineStreamInputFinished(stream)
        let n = Int(SherpaOnnxSpeakerEmbeddingExtractorDim(extractor))
        guard n == 256, SherpaOnnxSpeakerEmbeddingExtractorIsReady(extractor, stream) != 0,
              let raw = SherpaOnnxSpeakerEmbeddingExtractorComputeEmbedding(extractor, stream) else { return nil }
        defer { SherpaOnnxSpeakerEmbeddingExtractorDestroyEmbedding(raw) }
        let vector = UnsafeBufferPointer(start: raw, count: n)
        let norm = vector.reduce(Float.zero) { $0 + $1 * $1 }.squareRoot()
        guard norm.isFinite, norm > 0.001 else { return nil }
        return vector.map { $0 / norm }
    }
}
