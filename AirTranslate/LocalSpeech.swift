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
    private var focus: SpeakerFocus?
    private var active = false
    private var vad: OpaquePointer?
    private var denoiser: OpaquePointer?
    private var english: OpaquePointer?
    private var vietnamese: OpaquePointer?
    private var stream: OpaquePointer?
    private var buffer: ClauseBuffer
    var following: String { buffer.following }
    private let options: TranslationOptions
    private let wetFraction: Float
    private var delay = [Float]()
    private var preRoll = [Float]()
    private var window = [Float]()
    private var speechSamples = 0
    private var lastPass = 0
    private var leveler = SpeechLeveler()
    private var ticks = 0

    init(options: TranslationOptions, folder: URL = ModelPack.folder,
         source: EnglishEngine.Source = .compact, highAccuracyFolder: URL = ModelPack.accuracyFolder) throws {
        self.options = options
        // Nemotron retained more words through simulated room reflections
        // when more of the time-aligned original speech was preserved.
        wetFraction = source == .large && options.cleanup == .normal ? 0.25 : 0.65
        buffer = ClauseBuffer(latency: options.latency, english: options.language == .vietnamese)
        let paths = Paths(folder)
        defer { withExtendedLifetime(paths) {} }
        var gate = SherpaOnnxVadModelConfig()
        gate.silero_vad.model = paths.file("silero.onnx")
        gate.silero_vad.threshold = options.language == .vietnamese ? 0.42 : 0.49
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
            if options.english.focus { focus = try SpeakerFocus(folder: folder) }
            if source == .apple { return }
            let large = source == .large
            let englishPaths = large ? Paths(highAccuracyFolder) : paths
            defer { withExtendedLifetime(englishPaths) {} }
            var config = SherpaOnnxOnlineRecognizerConfig()
            config.feat_config.sample_rate = 16000
            config.feat_config.feature_dim = 80
            config.model_config.transducer.encoder = englishPaths.file("en-encoder.onnx")
            config.model_config.transducer.decoder = englishPaths.file("en-decoder.onnx")
            config.model_config.transducer.joiner = englishPaths.file("en-joiner.onnx")
            config.model_config.tokens = englishPaths.file("en-tokens.txt")
            config.model_config.num_threads = large ? 4 : 2
            let balanced = !large && options.latency != .instant
            let method = balanced ? "modified_beam_search" : "greedy_search"
            var hotwords = ""
            if balanced {
                let tokens = try String(contentsOf: folder.appending(path: "en-tokens.txt"), encoding: .utf8)
                let pieces = tokens.split(separator: "\n").compactMap { $0.split(separator: " ").first.map(String.init) }
                hotwords = options.english.tokenHints(vocabulary: Set(pieces))
            }
            english = method.withCString { value in
                config.decoding_method = value
                config.max_active_paths = 3
                return hotwords.withCString { data in
                    config.hotwords_buf = data
                    config.hotwords_buf_size = Int32(hotwords.utf8.count)
                    config.hotwords_score = 0.55
                    return SherpaOnnxCreateOnlineRecognizer(&config)
                }
            }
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

    func resetAfterGap() throws {
        if let stream { SherpaOnnxDestroyOnlineStream(stream) }
        stream = nil
        SherpaOnnxVoiceActivityDetectorReset(vad)
        if let denoiser { SherpaOnnxOnlineSpeechDenoiserReset(denoiser) }
        delay.removeAll(keepingCapacity: true)
        window.removeAll(keepingCapacity: true)
        preRoll.removeAll(keepingCapacity: true)
        speechSamples = 0
        lastPass = 0
        active = false
        try focus?.resetWindow()
        leveler = SpeechLeveler()
        buffer = ClauseBuffer(latency: options.latency, english: options.language == .vietnamese)
    }

    private func unpack(_ bytes: Data) throws -> [Float] {
        guard bytes.count == 1024 else { throw StreamFailure.microphone }
        let input = bytes.withUnsafeBytes { raw in
            (0..<512).map { Float(raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self)) / 32768 }
        }
        return input
    }

    func accept(_ bytes: Data) throws -> [String] {
        try accept(samples: unpack(bytes))
    }

    func inputForApple(_ bytes: Data) throws -> [Float] {
        let filtered = try condition(unpack(bytes))
        if !filtered.isEmpty { active = detect(filtered) }
        return filtered
    }

    private func condition(_ samples: [Float]) throws -> [Float] {
        ticks += 1
        if ticks % 32 == 0 {
            try CriticalTemperature.check(ProcessInfo.processInfo.thermalState)
        }
        let leveled = options.language == .english ? samples :
            leveler.process(samples, speechActive: active, wind: options.cleanup == .wind)
        if let focus {
            if focus.locked { return try focus.isolate(leveled) }
            try focus.observe(leveled)
        }
        // Drain the final dry tail when handing over to the isolator.
        var cleaned = try clean(leveled)
        if focus?.locked == true {
            cleaned.append(contentsOf: delay)
            delay.removeAll()
        }
        return cleaned
    }

    private func detect(_ cleaned: [Float]) -> Bool {
        SherpaOnnxVoiceActivityDetectorAcceptWaveform(vad, cleaned, Int32(cleaned.count))
        let speaking = SherpaOnnxVoiceActivityDetectorDetected(vad) != 0
        while SherpaOnnxVoiceActivityDetectorEmpty(vad) == 0 { SherpaOnnxVoiceActivityDetectorPop(vad) }

        return speaking
    }

    func accept(samples: [Float]) throws -> [String] {
        let cleaned = try condition(samples)
        guard !cleaned.isEmpty else { return [] }
        if cleaned.count <= 512 { return try recognize(cleaned) }
        // Speaker isolation returns short groups of samples. Preserve the
        // original 32 ms cadence for endpointing and decoder updates.
        var result = [String]()
        for start in stride(from: 0, to: cleaned.count, by: 512) {
            try Task.checkCancellation()
            result += try recognize(Array(cleaned[start..<min(cleaned.count, start + 512)]))
        }
        return result
    }

    private func recognize(_ cleaned: [Float]) throws -> [String] {
        let speaking = detect(cleaned)
        active = speaking
        if !speaking && speechSamples == 0 {
            preRoll.append(contentsOf: cleaned)
            let lookback = english == nil ? 6144 : 10240
            if preRoll.count > lookback { preRoll.removeFirst(preRoll.count - lookback) }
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
            let interval = options.latency == .instant ? 11200 : 17600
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
        guard let denoiser else { return samples }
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
        let dryFraction = 1 - wetFraction
        let mixed = (0..<count).map { dryFraction * delay[$0] + wetFraction * wet[$0] }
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
    let vocabulary: Set<String>

    private let speakerID: Int32

    init(folder: URL = ModelPack.folder, speaker: VietnameseSpeaker = .compact) throws {
        speakerID = speaker.id ?? 0
        if speaker.id != nil { try ExtraAsset.voices.verify() }
        vocabulary = try Self.words(in: folder)
        let paths = Paths(folder)
        defer { withExtendedLifetime(paths) {} }
        var config = SherpaOnnxOfflineTtsConfig()
        let extras = Paths(URL.applicationSupportDirectory)
        defer { withExtendedLifetime(extras) {} }
        config.model.vits.model = speaker.id == nil ? paths.file("voice.onnx") : extras.file(ExtraAsset.voices.rawValue)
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

    static func words(in folder: URL = ModelPack.folder) throws -> Set<String> {
        let dictionary = try String(contentsOf: folder.appending(path: "lexicon-vi.txt"), encoding: .utf8)
        return Set(dictionary.split(separator: "\n").map { String($0.prefix { $0 != " " }) })
    }

    // Vietnamese-only fragments can still contain local abbreviations.
    private static let letters = Dictionary(uniqueKeysWithValues: zip(
        "abcdefghijklmnopqrstuvwxyz",
        ["a", "bê", "xê", "dê", "e", "ép", "giê", "hát", "i", "giây", "ca", "lờ", "mờ",
         "nờ", "ô", "pê", "quy", "rờ", "ét", "tê", "u", "vê", "vê kép", "ích", "i dài", "dét"]
    ))

    private func pronounce(_ text: String) -> String {
        var result = ""
        var word = ""
        for c in text.lowercased().precomposedStringWithCanonicalMapping + " " {
            if c.isLetter { word.append(c); continue }
            if !word.isEmpty {
                let names = word.compactMap { Self.letters[$0] }
                if !vocabulary.contains(word), names.count == word.count, word.count <= 12 {
                    result += names.joined(separator: " ")
                } else {
                    result += word
                }
                word.removeAll(keepingCapacity: true)
            }
            result.append(c)
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    func synthesize(_ text: String, multiplier: Float = 1) -> [Float]? {
        var settings = SherpaOnnxGenerationConfig()
        settings.sid = speakerID
        // Match the published per-speaker timing. The app's speed setting
        // is then applied uniformly to the audio graph.
        let lengthScale: Float = (1...3).contains(speakerID) ? 1.2 : 1
        settings.speed = multiplier / lengthScale
        settings.silence_scale = 0.2
        guard let audio = SherpaOnnxOfflineTtsGenerateWithConfig(tts, pronounce(text), &settings, nil, nil)
        else { return nil }
        defer { SherpaOnnxDestroyOfflineTtsGeneratedAudio(audio) }
        let value = audio.pointee
        guard value.n > 0, value.n <= value.sample_rate * 30, let samples = value.samples else { return nil }
        return SpeechSamples.resample(UnsafeBufferPointer(start: samples, count: Int(value.n)),
                                      rate: Double(value.sample_rate))
    }
}
