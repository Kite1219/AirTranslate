import Foundation
import SherpaOnnxC

/// Keep all filenames alive for the complete native configuration call.
private final class Paths {
    private let directory: URL
    private var strings: [UnsafeMutablePointer<CChar>] = []
    init(_ directory: URL) { self.directory = directory }
    func file(_ name: String) -> UnsafePointer<CChar> {
        let value = strdup(directory.appending(path: name).path)!
        strings.append(value)
        return UnsafePointer(value)
    }
    deinit { for value in strings { free(value) } }
}

/// Owned by the single recognition worker. No model calls run in the audio tap.
final class SpeechFrontEnd {
    private var vad: OpaquePointer?
    private var denoiser: OpaquePointer?
    private var english: OpaquePointer?
    private var vietnamese: OpaquePointer?
    private var stream: OpaquePointer?
    private var buffer: ClauseBuffer
    private let options: TranslationOptions
    private var delay = [Float]()
    private var preRoll = [Float]()
    private var window = [Float]()
    private var speechSamples = 0
    private var lastPass = 0
    private var hot = false
    private var ticks = 0

    init(options: TranslationOptions, folder: URL = ModelPack.folder) throws {
        self.options = options
        buffer = ClauseBuffer(latency: options.latency)
        let paths = Paths(folder)
        defer { withExtendedLifetime(paths) {} }
        var gate = SherpaOnnxVadModelConfig()
        gate.silero_vad.model = paths.file("silero.onnx")
        gate.silero_vad.threshold = 0.49
        gate.silero_vad.min_speech_duration = 0.14
        gate.silero_vad.min_silence_duration = options.latency == .instant ? 0.30 : 0.43
        gate.silero_vad.window_size = 512
        gate.silero_vad.max_speech_duration = 24
        gate.sample_rate = 16000
        gate.num_threads = 1
        vad = SherpaOnnxCreateVoiceActivityDetector(&gate, 32)
        guard vad != nil else { throw StreamFailure.models }

        if options.cleanup != .off {
            var config = SherpaOnnxOnlineSpeechDenoiserConfig()
            config.model.gtcrn.model = paths.file("gtcrn.onnx")
            config.model.num_threads = 1
            denoiser = SherpaOnnxCreateOnlineSpeechDenoiser(&config)
            guard denoiser != nil else { throw StreamFailure.models }
        }
        if options.language == .vietnamese {
            var config = SherpaOnnxOnlineRecognizerConfig()
            config.feat_config.sample_rate = 16000
            config.feat_config.feature_dim = 80
            config.model_config.transducer.encoder = paths.file("en-encoder.onnx")
            config.model_config.transducer.decoder = paths.file("en-decoder.onnx")
            config.model_config.transducer.joiner = paths.file("en-joiner.onnx")
            config.model_config.tokens = paths.file("en-tokens.txt")
            config.model_config.num_threads = 2
            english = SherpaOnnxCreateOnlineRecognizer(&config)
            guard english != nil else { throw StreamFailure.models }
        } else {
            var config = SherpaOnnxOfflineRecognizerConfig()
            config.feat_config.sample_rate = 16000
            config.feat_config.feature_dim = 80
            config.model_config.transducer.encoder = paths.file("vi-encoder.onnx")
            config.model_config.transducer.decoder = paths.file("vi-decoder.onnx")
            config.model_config.transducer.joiner = paths.file("vi-joiner.onnx")
            config.model_config.tokens = paths.file("vi-tokens.txt")
            config.model_config.num_threads = 2
            vietnamese = SherpaOnnxCreateOfflineRecognizer(&config)
            guard vietnamese != nil else { throw StreamFailure.models }
        }
    }

    deinit {
        if let stream { SherpaOnnxDestroyOnlineStream(stream) }
        if let english { SherpaOnnxDestroyOnlineRecognizer(english) }
        if let vietnamese { SherpaOnnxDestroyOfflineRecognizer(vietnamese) }
        if let vad { SherpaOnnxDestroyVoiceActivityDetector(vad) }
        if let denoiser { SherpaOnnxDestroyOnlineSpeechDenoiser(denoiser) }
    }

    func accept(_ bytes: Data) throws -> [String] {
        guard bytes.count == 1024 else { throw StreamFailure.microphone }
        let input = bytes.withUnsafeBytes { raw in
            (0..<512).map { Float(raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self)) / 32768 }
        }
        return try accept(samples: input)
    }

    func accept(samples: [Float]) throws -> [String] {
        ticks += 1
        if ticks % 32 == 0 {
            switch ProcessInfo.processInfo.thermalState {
            case .critical: throw StreamFailure.hot
            case .serious: hot = true
            default: break
            }
        }
        let cleaned = try clean(samples)
        SherpaOnnxVoiceActivityDetectorAcceptWaveform(vad, cleaned, Int32(cleaned.count))
        let speaking = SherpaOnnxVoiceActivityDetectorDetected(vad) != 0
        while SherpaOnnxVoiceActivityDetectorEmpty(vad) == 0 { SherpaOnnxVoiceActivityDetectorPop(vad) }

        if !speaking && speechSamples == 0 {
            preRoll.append(contentsOf: cleaned)
            if preRoll.count > 6144 { preRoll.removeFirst(preRoll.count - 6144) }
            return []
        }
        var chunk = cleaned
        if speechSamples == 0 {
            chunk = preRoll + cleaned
            preRoll.removeAll(keepingCapacity: true)
        }
        speechSamples += chunk.count
        let seconds = Double(speechSamples) / 16000
        // Carry real overlapping sound across a forced rotation. Reset the
        // native VAD history as well, even when there has been no silence.
        let rotation = speaking && seconds >= (english == nil ? 5.5 : 22.0)
        let final = !speaking || rotation
        let text: String?
        if let english {
            text = try streamEnglish(english, samples: chunk, final: final)
            preRoll.append(contentsOf: cleaned)
            if preRoll.count > 5120 { preRoll.removeFirst(preRoll.count - 5120) }
        } else {
            window.append(contentsOf: chunk)
            let interval = hot ? 32000 : (options.latency == .instant ? 11200 : 17600)
            guard final || speechSamples - lastPass >= interval else { return [] }
            lastPass = speechSamples
            text = try decodeVietnamese()
            if rotation { preRoll = Array(window.suffix(5120)) }
        }
        if final {
            speechSamples = 0
            lastPass = 0
            window.removeAll(keepingCapacity: true)
            if rotation {
                SherpaOnnxVoiceActivityDetectorReset(vad)
                SherpaOnnxVoiceActivityDetectorAcceptWaveform(vad, preRoll, Int32(preRoll.count))
            } else {
                preRoll.removeAll(keepingCapacity: true)
            }
        }
        guard let text else { return [] }
        return buffer.observe(text, seconds: seconds, final: final, continuing: rotation)
    }

    private func clean(_ samples: [Float]) throws -> [Float] {
        guard let denoiser, !hot else { return samples }
        guard let result = SherpaOnnxOnlineSpeechDenoiserRun(denoiser, samples, Int32(samples.count), 16000)
        else { throw StreamFailure.models }
        defer { SherpaOnnxDestroyDenoisedAudio(result) }
        let count = Int(result.pointee.n)
        guard count > 0, let data = result.pointee.samples else { throw StreamFailure.models }
        let wet = UnsafeBufferPointer(start: data, count: count)
        if options.cleanup == .strong { return Array(wet) }
        // GTCRN's first 512-sample input returns only 256 samples. Align the
        // dry delayed signal to that output before mixing to avoid double speech.
        delay.append(contentsOf: samples)
        guard count <= delay.count else { throw StreamFailure.models }
        let mixed = (0..<count).map { 0.35 * delay[$0] + 0.65 * wet[$0] }
        delay.removeFirst(count)
        return mixed
    }

    private func streamEnglish(_ recognizer: OpaquePointer, samples: [Float], final: Bool) throws -> String? {
        if stream == nil { stream = SherpaOnnxCreateOnlineStream(recognizer) }
        guard let stream else { throw StreamFailure.models }
        SherpaOnnxOnlineStreamAcceptWaveform(stream, 16000, samples, Int32(samples.count))
        if final {
            let padding = [Float](repeating: 0, count: 14400)
            SherpaOnnxOnlineStreamAcceptWaveform(stream, 16000, padding, Int32(padding.count))
            SherpaOnnxOnlineStreamInputFinished(stream)
        }
        var decoded = false
        while SherpaOnnxIsOnlineStreamReady(recognizer, stream) != 0 {
            SherpaOnnxDecodeOnlineStream(recognizer, stream)
            decoded = true
        }
        guard final || decoded else { return nil }
        guard let result = SherpaOnnxGetOnlineStreamResult(recognizer, stream) else { throw StreamFailure.models }
        defer {
            SherpaOnnxDestroyOnlineRecognizerResult(result)
            if final {
                SherpaOnnxDestroyOnlineStream(stream)
                self.stream = nil
            }
        }
        return String(cString: result.pointee.text)
    }

    private func decodeVietnamese() throws -> String {
        guard let vietnamese, let input = SherpaOnnxCreateOfflineStream(vietnamese) else { throw StreamFailure.models }
        defer { SherpaOnnxDestroyOfflineStream(input) }
        SherpaOnnxAcceptWaveformOffline(input, 16000, window, Int32(window.count))
        SherpaOnnxDecodeOfflineStream(vietnamese, input)
        guard let result = SherpaOnnxGetOfflineStreamResult(input) else { throw StreamFailure.models }
        defer { SherpaOnnxDestroyOfflineRecognizerResult(result) }
        return String(cString: result.pointee.text)
    }
}

final class VietnameseVoice {
    private let tts: OpaquePointer
    private let vocabulary: Set<String>

    init(folder: URL = ModelPack.folder) throws {
        let dictionary = try String(contentsOf: folder.appending(path: "lexicon-vi.txt"), encoding: .utf8)
        vocabulary = Set(dictionary.split(separator: "\n").map { String($0.prefix { $0 != " " }) })
        let paths = Paths(folder)
        defer { withExtendedLifetime(paths) {} }
        var config = SherpaOnnxOfflineTtsConfig()
        config.model.vits.model = paths.file("voice.onnx")
        config.model.vits.tokens = paths.file("voice-tokens.txt")
        config.model.vits.lexicon = paths.file("lexicon-vi.txt")
        config.rule_fsts = paths.file("vietnamese_tn.fst")
        config.model.vits.noise_scale = 0.667
        config.model.vits.noise_scale_w = 0.8
        config.model.vits.length_scale = 1
        config.model.num_threads = 2
        config.max_num_sentences = 1
        config.silence_scale = 0.2
        guard let voice = SherpaOnnxCreateOfflineTts(&config) else { throw StreamFailure.voice }
        tts = voice
    }

    deinit { SherpaOnnxDestroyOfflineTts(tts) }

    func synthesize(_ text: String, speed: Speed) -> [Float]? {
        // Unknown names can disappear in lexicon-based VITS. Render the whole
        // phrase with the installed system voice when a syllable is missing.
        let words = text.lowercased().split { !$0.isLetter }
        guard words.allSatisfy({ vocabulary.contains(String($0)) }) else { return nil }
        var settings = SherpaOnnxGenerationConfig()
        settings.speed = speed == .slow ? 0.85 : (speed == .fast ? 1.15 : 1)
        settings.silence_scale = 0.2
        guard let audio = SherpaOnnxOfflineTtsGenerateWithConfig(tts, text, &settings, nil, nil)
        else { return nil }
        defer { SherpaOnnxDestroyOfflineTtsGeneratedAudio(audio) }
        let value = audio.pointee
        guard value.n > 0, value.n <= value.sample_rate * 30, let samples = value.samples else { return nil }
        return SpeechSamples.resample(UnsafeBufferPointer(start: samples, count: Int(value.n)),
                                      rate: Double(value.sample_rate))
    }
}
