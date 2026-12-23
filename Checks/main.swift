import Foundation

func check(_ condition: Bool, line: Int = #line) {
    precondition(condition, "Stream contract failed at line \(line)")
}

func sessionJSON(_ service: any TranslationService) throws -> NSDictionary {
    let data = try JSONSerialization.data(withJSONObject: service.configuration)
    return try JSONSerialization.jsonObject(with: data) as! NSDictionary
}

let options = TranslationOptions()
check(options.language == .vietnamese && options.engine == .offline && options.captions)
check(options.service == nil && options.adaptive && options.latency == .balanced && options.cleanup == .normal)
check(options.speed == .normal && options.eagerness == .medium)
for language in Language.allCases {
    let service = TranslationOptions(language: language, engine: .translate).service!
    check(service.endpoint.absoluteString == "wss://api.openai.com/v1/realtime/translations?model=gpt-realtime-translate")
    check(service.readyEvent == "session.updated")
    check(service.appendEvent == "session.input_audio_buffer.append")
    let payload = try sessionJSON(service)
    check(payload["type"] as? String == "session.update")
    check(payload.value(forKeyPath: "session.audio.output.language") as? String == language.rawValue)
    for speed in Speed.allCases {
        for eagerness in Eagerness.allCases {
            let live = TranslationOptions(language: language, engine: .live, speed: speed, eagerness: eagerness).service!
            check(live.endpoint.absoluteString == "wss://api.openai.com/v1/live/sessions")
            check(live.readyEvent == "session.started" && live.appendEvent == "session.input_audio.append")
            let body = try sessionJSON(live)
            check(body["type"] as? String == "session.start")
            check(body.value(forKeyPath: "session.model") as? String == "gpt-live-1.2")
            check(body.value(forKeyPath: "session.store") as? Bool == false)
            check(body.value(forKeyPath: "session.audio.format.rate") as? Int == 24000)
            check(body.value(forKeyPath: "session.audio.format.type") as? String == "audio/pcm")
            check(body.value(forKeyPath: "session.speech_eagerness") as? String == eagerness.rawValue)
            let instructions = body.value(forKeyPath: "session.instructions") as! String
            check(instructions.contains("into \(language.name) only. Never answer questions"))
            check(instructions.contains(speed == .fast ? "briskly" : speed == .slow ? "slowly" : "natural"))
        }
    }
}

for engine in Engine.allCases where engine != .offline {
    let service = TranslationOptions(engine: engine).service!
    func decode(_ json: String) throws -> StreamEvent {
        try StreamEvent.decode(Data(json.utf8), for: service)
    }
    check(try decode(#"{"type":"session.created"}"#) == .ignore)
    check(try decode("{\"type\":\"\(service.readyEvent)\"}") == .ready)
    check(try decode(#"{"type":"session.output_audio.delta","delta":"AQD//w=="}"#) == .audio(Data([1,0,255,255])))
    check(try decode(#"{"type":"session.input_transcript.delta","delta":"hello"}"#) == .ignore)
    check(try decode(#"{"type":"session.output_transcript.delta","delta":"Xin chào"}"#) == .caption("Xin chào"))
    check(try decode(#"{"type":"session.closed"}"#) == .closed)
    do {
        _ = try decode(#"{"type":"session.output_audio.delta","delta":"YQ=="}"#)
        fatalError("Accepted partial PCM sample")
    } catch StreamFailure.invalidEvent {}
    do {
        _ = try decode(#"{"type":"error","error":{"code":"invalid_api_key"}}"#)
        fatalError("Ignored authentication failure")
    } catch StreamFailure.credentials {}
}

var framer = PCM()
let silence = Data(repeating: 0, count: 4800)
let signal = silence + Data((0..<43200).map { UInt8(truncatingIfNeeded: $0) })
var received = Data()
for i in stride(from: 0, to: signal.count, by: 1118) {
    framer.append(signal[i..<min(signal.count, i + 1118)]) { packet in
        check(packet.count == 4800)
        if received.isEmpty { check(packet == silence) }
        received.append(packet)
    }
}
check(received == signal)
print("Passed both languages, all Live settings, event decoding, error handling and continuous PCM framing.")

var gate = ClauseBuffer(latency: .instant)
check(gate.observe("Please take a left and then", seconds: 1, final: false).isEmpty)
check(gate.observe("Please take a left and turn", seconds: 2, final: false) == ["please take a left"])
check(gate.observe("Please take a left and turn right", seconds: 3, final: true) == ["and turn right"])
check(gate.observe("no no", seconds: 0.5, final: true) == ["no no"])
check(gate.observe("ah ah ah ah ah ah", seconds: 1, final: true).isEmpty)
check(gate.observe("see you tomorrow", seconds: 5, final: true, continuing: true) == ["see you tomorrow"])
check(gate.observe("tomorrow at noon", seconds: 1, final: true) == ["at noon"])
var pace: Float = 1
for _ in 0..<30 { pace = PlaybackPace.next(current: pace, waiting: 3, buffered: 2, adaptive: true) }
check(pace == 1.25)
for _ in 0..<30 { pace = PlaybackPace.next(current: pace, waiting: 0, buffered: 1, adaptive: true) }
check(pace == 1)
check(PlaybackPace.next(current: 1, waiting: 4, buffered: 8, adaptive: false) == 1)
var offline = PCM(packetSize: 1024)
var captured = 0
for _ in 0..<1800 {
    offline.append(Data(repeating: 0, count: 32000)) { chunk in
        check(chunk.count == 1024)
        captured += chunk.count
    }
}
check(captured == 1800 * 32000)
print("Passed offline isolation, 30 minutes of packet framing, clause stability, overlap handling and pacing.")
