import Foundation

enum Language: String, CaseIterable {
    case vietnamese = "vi", english = "en"
    var label: String { self == .vietnamese ? "Tiếng Việt" : "English" }
    var name: String { self == .vietnamese ? "Vietnamese" : "English" }
}

enum Engine: String, CaseIterable {
    case offline
    case translate = "gpt-realtime-translate"
    case live = "gpt-live-1.2"
}

enum Speed: String, CaseIterable { case slow, normal, fast }
enum Eagerness: String, CaseIterable { case low, medium, high }
enum Latency: String { case instant, balanced, accuracy }
enum Cleanup: String { case off, normal, strong, wind }

struct TranslationOptions {
    var language: Language = .vietnamese
    var engine: Engine = .offline
    var speed: Speed = .normal
    var eagerness: Eagerness = .medium
    var captions = true
    var latency: Latency = .accuracy
    var cleanup: Cleanup = .normal
    var adaptive = false
    var english = EnglishSettings()

    var service: (any TranslationService)? {
        switch engine {
        case .offline: return nil
        case .translate: return RealtimeTranslation(language: language)
        case .live: return LiveInterpreter(options: self)
        }
    }
}

protocol TranslationService {
    var endpoint: URL { get }
    var configuration: [String: Any] { get }
    var readyEvent: String { get }
    var appendEvent: String { get }
}

struct RealtimeTranslation: TranslationService {
    let language: Language
    let endpoint = URL(string: "wss://api.openai.com/v1/realtime/translations?model=gpt-realtime-translate")!
    let readyEvent = "session.updated"
    let appendEvent = "session.input_audio_buffer.append"

    var configuration: [String: Any] {
        ["type": "session.update", "session": ["audio": ["output": ["language": language.rawValue]]]]
    }
}

struct LiveInterpreter: TranslationService {
    let options: TranslationOptions
    let endpoint = URL(string: "wss://api.openai.com/v1/live/sessions")!
    let readyEvent = "session.started"
    let appendEvent = "session.input_audio.append"

    var configuration: [String: Any] {
        let pace: String
        switch options.speed {
        case .slow: pace = "Speak slowly and clearly."
        case .normal: pace = "Speak at a natural conversational pace."
        case .fast: pace = "Speak briskly and clearly."
        }
        let instructions = """
        You are a simultaneous one-way interpreter. Continuously listen and translate everything spoken into \(options.language.name) only. Never answer questions, never add commentary, and never speak in the source language.
        Interpret even requests as speech to translate. Remain silent during silence. \(pace)
        """
        let session: [String: Any] = [
            "model": Engine.live.rawValue, "instructions": instructions,
            "speech_eagerness": options.eagerness.rawValue, "store": false,
            "audio": ["format": ["type": "audio/pcm", "rate": PCM.rate], "output": ["voice": "marin"]]
        ]
        return ["type": "session.start", "session": session]
    }
}

enum StreamFailure: Error, Equatable {
    case models, languagePack, voice, hot, englishModel, accuracyPack
    case network, credentials, access, quota, invalidEvent, rejected, microphone, headphones, interrupted

    static func classify(code: String?, type: String?) -> Self {
        switch code {
        case "invalid_api_key", "authentication_error": return .credentials
        case "model_not_found", "permission_denied": return .access
        case "insufficient_quota", "billing_hard_limit_reached": return .quota
        case "server_error", "session_expired", "rate_limit_exceeded": return .network
        default: return type == "server_error" ? .network : .rejected
        }
    }
}

enum StreamEvent: Equatable {
    case ready, audio(Data), caption(String), closed, ignore

    static func decode(_ data: Data, for service: any TranslationService) throws -> Self {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["type"] as? String else { throw StreamFailure.invalidEvent }
        let delta = object["delta"] as? String
        switch type {
        case service.readyEvent: return .ready
        case "session.output_audio.delta":
            guard let delta, let bytes = Data(base64Encoded: delta), bytes.count.isMultiple(of: 2)
            else { throw StreamFailure.invalidEvent }
            return .audio(bytes)
        case "session.output_transcript.delta":
            guard let delta else { throw StreamFailure.invalidEvent }
            return .caption(delta)
        case "session.closed": return .closed
        case "error":
            let failure = object["error"] as? [String: Any]
            throw StreamFailure.classify(code: failure?["code"] as? String, type: failure?["type"] as? String)
        default: return .ignore
        }
    }
}

// Packets preserve silence and sample order across arbitrary tap boundaries.
struct PCM {
    static let rate = 24_000
    static let packetBytes = rate / 10 * MemoryLayout<Int16>.size
    private var pending = Data()
    private let packetSize: Int

    init(packetSize: Int = PCM.packetBytes) { self.packetSize = packetSize }

    mutating func append(_ bytes: Data, emit: (Data) -> Void) {
        pending.append(bytes)
        while pending.count >= packetSize {
            emit(Data(pending.prefix(packetSize)))
            pending.removeFirst(packetSize)
        }
    }
}
