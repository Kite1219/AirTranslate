import Foundation
import SherpaOnnxC

/// A fresh reference per Start. Run only on the serial decoder worker.
/// Pass the opening words to recognition while finding a consistent voice.
final class SpeakerFocus {
    private var extractor: OpaquePointer?
    private var vad: OpaquePointer?
    private var isolation: OpaquePointer?
    private var first = [Float]()
    private var reference = [Float]()
    private var window = [Float]()
    private var quiet = 0
    private var batch = [Float]()
    private var input = [Float]()
    private var output = [Float]()
    private var hangover = 0
    private var target = [Float]()
    private var check = [Float]()
    private var continuing = false
    var locked: Bool { !reference.isEmpty }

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

    func resetWindow() throws {
        quiet = 0
        first.removeAll()
        window.removeAll()
        batch.removeAll()
        input.removeAll()
        output.removeAll()
        hangover = 0
        check.removeAll()
        continuing = false
        SherpaOnnxVoiceActivityDetectorReset(vad)
        SherpaOnnxOnlineSpeechDenoiserReset(isolation)
        if locked { try enroll() }
    }

    private func enroll() throws {
        guard SherpaOnnxOnlineSpeechDenoiserSetVoiceSample(
            isolation, reference, Int32(reference.count), 16000
        ) == 0 else { throw StreamFailure.models }
    }

    func observe(_ samples: [Float]) throws {
        guard !locked else { return }
        SherpaOnnxVoiceActivityDetectorAcceptWaveform(vad, samples, Int32(samples.count))
        while SherpaOnnxVoiceActivityDetectorEmpty(vad) == 0 { SherpaOnnxVoiceActivityDetectorPop(vad) }
        guard SherpaOnnxVoiceActivityDetectorDetected(vad) != 0 else {
            quiet = min(94, quiet + 1)
            if quiet == 94 && (!window.isEmpty || !first.isEmpty) {
                window.removeAll()
                first.removeAll()
            }
            return
        }
        quiet = 0
        window.append(contentsOf: samples)
        guard window.count >= 24576 else { return }
        let current = window
        window = []
        if !first.isEmpty, let a = embedding(first), let b = embedding(current),
           zip(a, b).reduce(Float.zero, { $0 + $1.0 * $1.1 }) >= 0.24 {
            reference = first + current
            first = []
            try enroll()
            guard let voice = embedding(reference) else { throw StreamFailure.models }
            target = voice
        } else {
            first = current
        }
    }

    /// Reduce faint remnants of competing voices. Compare energy
    /// against the aligned input instead of imposing a fixed distance cutoff.
    func isolate(_ samples: [Float]) throws -> [Float] {
        batch.append(contentsOf: samples)
        // Process two energy intervals per call. Four calls fill one voice
        // check. The first extra frame covers the STFT delay.
        let minimum = 4096 + (input.isEmpty ? 512 : 0)
        guard batch.count >= minimum else { return [] }
        guard locked, let result = SherpaOnnxOnlineSpeechDenoiserRun(
            isolation, batch, Int32(batch.count), 16000
        ) else { throw StreamFailure.models }
        defer { SherpaOnnxDestroyDenoisedAudio(result) }
        input.append(contentsOf: batch)
        batch.removeAll(keepingCapacity: true)
        let count = Int(result.pointee.n)
        guard input.count <= 32000, count >= 0, count + output.count <= input.count else {
            throw StreamFailure.models
        }
        if count > 0 {
            guard let data = result.pointee.samples else { throw StreamFailure.models }
            let values = UnsafeBufferPointer(start: data, count: count)
            guard values.allSatisfy(\.isFinite) else { throw StreamFailure.models }
            output.append(contentsOf: values)
        }
        var accepted = [Float]()
        let size = 2048
        while output.count >= size {
            let dry = input.prefix(size).reduce(Float.zero) { $0 + $1 * $1 }
            let wet = output.prefix(size).reduce(Float.zero) { $0 + $1 * $1 }
            if wet > max(0.000001, dry * 0.0081) { hangover = 3 }
            if hangover > 0 {
                accepted.append(contentsOf: output.prefix(size))
                hangover -= 1
            } else {
                accepted.append(contentsOf: repeatElement(0, count: size))
            }
            input.removeFirst(size)
            output.removeFirst(size)
        }
        // A competing voice can survive extraction, especially when the
        // selected speaker is silent. Check the isolated signal itself.
        check.append(contentsOf: accepted)
        guard check.count >= 16384 else { return [] }
        let block = Array(check.prefix(16384))
        check.removeFirst(block.count)
        var score: Float = 0
        if block.contains(where: { abs($0) > 0.001 }), let vector = embedding(block) {
            score = zip(target, vector).reduce(Float.zero) { $0 + $1.0 * $1.1 }
        }
        let keep = score >= (continuing ? 0.12 : 0.24)
        continuing = score >= 0.24
        return keep ? block : [Float](repeating: 0, count: block.count)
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
