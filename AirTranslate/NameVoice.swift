import Foundation
import SherpaOnnxC

/// One fixed US English companion per Vietnamese voice. These IDs refer to
/// the exact LibriTTS-R export pinned by Checks/english_voice.py.
final class NameVoice {
    private let engine: OpaquePointer
    private let dictionary: Set<String>

    init() throws {
        guard let root = Bundle.main.resourceURL?.appending(path: "NameVoice") else {
            throw StreamFailure.voice
        }
        let names = root.appending(path: "names.txt")
        let lexicon = try String(contentsOf: names, encoding: .utf8)
        dictionary = Set(lexicon.split(separator: "\n").map { String($0.prefix { $0 != " " }) })
        var config = SherpaOnnxOfflineTtsConfig()
        config.model.num_threads = 2
        config.model.vits.noise_scale = 0.667
        config.model.vits.noise_scale_w = 0.8
        config.model.vits.length_scale = 1
        config.max_num_sentences = 1
        let handle = root.appending(path: "en_US-libritts_r-medium.onnx").path.withCString { model in
            root.appending(path: "tokens.txt").path.withCString { tokens in
                names.path.withCString { lexicon in
                    config.model.vits.model = model
                    config.model.vits.tokens = tokens
                    config.model.vits.lexicon = lexicon
                    return SherpaOnnxCreateOfflineTts(&config)
                }
            }
        }
        guard let handle else { throw StreamFailure.voice }
        engine = handle
    }

    deinit { SherpaOnnxDestroyOfflineTts(engine) }

    func audio(_ text: String, speaker: VietnameseSpeaker, multiplier: Float,
               useSystemForUnknown: Bool) -> [Float]? {
        let words = text.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
        guard !words.isEmpty else { return nil }
        if useSystemForUnknown && words.contains(where: { !dictionary.contains($0) }) { return nil }
        let input = words.map { word in
            dictionary.contains(word) ? word : word.map(String.init).joined(separator: " ")
        }.joined(separator: " ")
        var config = SherpaOnnxGenerationConfig()
        switch speaker {
        case .ngocLan: config.sid = 560
        case .minhAnh: config.sid = 355
        case .quangHuy: config.sid = 508
        case .thuHa: config.sid = 150
        case .yenNhi: config.sid = 656
        case .automatic, .compact: config.sid = 283
        }
        config.speed = multiplier
        config.silence_scale = 0.2
        guard let audio = SherpaOnnxOfflineTtsGenerateWithConfig(engine, input, &config, nil, nil) else { return nil }
        defer { SherpaOnnxDestroyOfflineTtsGeneratedAudio(audio) }
        let result = audio.pointee
        guard result.n > 0, result.n <= result.sample_rate * 20, let data = result.samples else { return nil }
        return SpeechSamples.resample(UnsafeBufferPointer(start: data, count: Int(result.n)),
                                      rate: Double(result.sample_rate))
    }
}
