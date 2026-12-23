import Foundation
import SherpaOnnxC

/// Compare new speech with the first two seconds of sustained speech.
/// All features are transient and scoped to this run. No identity lookup.
final class SpeakerFocus {
    private var extractor: OpaquePointer?
    private var vad: OpaquePointer?
    private var target = [Float]()
    private var window = [Float]()
    private var prior = [Float]()
    private var active = false

    init(folder: URL) throws {
        try ExtraAsset.speaker.verify()
        var options = SherpaOnnxSpeakerEmbeddingExtractorConfig()
        options.num_threads = 2
        let compute = Bundle.main.path(forResource: "FocusCompute", ofType: "txt")
        let backend = compute.map { "coreml:" + $0 } ?? "cpu"
        extractor = ExtraAsset.speaker.location.path.withCString { file in
            backend.withCString { provider in
                options.model = file
                options.provider = provider
                return SherpaOnnxCreateSpeakerEmbeddingExtractor(&options)
            }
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
        if let extractor { SherpaOnnxDestroySpeakerEmbeddingExtractor(extractor) }
        if let vad { SherpaOnnxDestroyVoiceActivityDetector(vad) }
    }

    func resetWindow() {
        active = false
        prior.removeAll()
        window.removeAll()
        SherpaOnnxVoiceActivityDetectorReset(vad)
    }

    func process(_ samples: [Float]) -> [Float] {
        SherpaOnnxVoiceActivityDetectorAcceptWaveform(vad, samples, Int32(samples.count))
        while SherpaOnnxVoiceActivityDetectorEmpty(vad) == 0 { SherpaOnnxVoiceActivityDetectorPop(vad) }
        let speaking = SherpaOnnxVoiceActivityDetectorDetected(vad) != 0
        if !active && !speaking {
            // Hold 320 ms before onset so an excluded voice cannot leak in
            // as pre-roll. Preserve the time base through pauses.
            prior.append(contentsOf: samples)
            let n = max(0, prior.count - 5120)
            prior.removeFirst(n)
            return [Float](repeating: 0, count: n)
        }
        if !active {
            window = prior
            prior = []
        }
        active = speaking
        window.append(contentsOf: samples)
        guard !speaking || window.count >= 32_000 else { return [] }
        let block = window
        window = []
        // Short or unclear utterances pass through rather than losing replies.
        guard block.count >= 22_400, let vec = embedding(block) else { return block }
        if target.isEmpty {
            if block.count >= 32_000 { target = vec }
            return block
        }
        let cosine = zip(target, vec).reduce(Float.zero) { $0 + $1.0 * $1.1 }
        return cosine < 0.21 ? [Float](repeating: 0, count: block.count) : block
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
