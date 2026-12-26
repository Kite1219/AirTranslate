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
check(options.service == nil && !options.adaptive && options.latency == .accuracy && options.cleanup == .normal)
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
check(gate.observe("Please take a left and turn", seconds: 2, final: false) == ["Please take a left"])
check(gate.observe("Please take a left and turn right", seconds: 3, final: true) == ["and turn right"])
check(gate.observe("no no", seconds: 0.5, final: true) == ["no no"])
check(gate.observe("ah ah ah ah ah ah", seconds: 1, final: true).isEmpty)
check(gate.observe("see you tomorrow", seconds: 5, final: true, continuing: true) == ["see you tomorrow"])
check(gate.observe("tomorrow at noon", seconds: 1, final: true) == ["at noon"])
// Reproduce the old five-phrase stop, then simulate sustained overload.
let clockStart = ContinuousClock.now
var backlog = LiveClauses()
for i in 0..<8 {
    check(!backlog.append(.init(text: "phrase \(i)", time: clockStart), now: clockStart))
}
for i in 0..<8 { check(backlog.take(combine: false).text == "phrase \(i)") }
var oldest = 0
var gaps = 0
for i in 0..<1800 {
    let now = clockStart.advanced(by: .seconds(i))
    if backlog.append(.init(text: String(i), time: now), now: now) { gaps += 1 }
    check(backlog.count <= 11)
    if i % 3 == 2 {
        let n = Int(backlog.take(combine: false).text)!
        check(n >= oldest && i - n <= 10)
        oldest = n + 1
    }
}
check(gaps > 0 && !backlog.isEmpty)
while !backlog.isEmpty { oldest = Int(backlog.take(combine: false).text)! }
check(oldest == 1799)
check(!backlog.append(.init(text: "still running", time: clockStart), now: clockStart))
check(backlog.take(combine: true).text == "still running")

var pace = CatchUp()
check(Speed.slow.playbackRate == 0.82 && Speed.normal.playbackRate == 1 && Speed.fast.playbackRate == 1.22)
check(pace.multiplier(waiting: 8, enabled: false) == 1)
check(pace.multiplier(waiting: 3, enabled: true) == 1)
check(pace.multiplier(waiting: 4, enabled: true) == 1.06)
check(pace.multiplier(waiting: 2, enabled: true) == 1.06)
check(pace.multiplier(waiting: 1, enabled: true) == 1)

for state: ProcessInfo.ThermalState in [.nominal, .fair, .serious, .serious, .fair] {
    try CriticalTemperature.check(state)
}
do {
    try CriticalTemperature.check(.critical)
    fatalError("Critical thermal condition ignored")
} catch StreamFailure.hot {}

var gain = SpeechLeveler()
let quiet: [Float] = (0..<512).map { i in 0.002 * Float(sin(Double(i) * 0.13)) }
let zero = [Float](repeating: 0, count: 512)
check(gain.process(zero, speechActive: false) == zero)
for _ in 0..<24 { _ = gain.process(quiet, speechActive: true) }
check(gain.process(quiet, speechActive: true).max()! > 0.01)
check(gain.process([1, -1, 0, 1, -1], speechActive: true).allSatisfy { abs($0) <= 0.881 })
print("Passed backlog recovery, steady speed, critical-temperature protection and quiet-speech gain checks.")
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


// English → Vietnamese trial. Test the bytes and boundaries on both sides
// of Apple's translation operation without inventing a simulator translation.
let salonWords = "a little shorter but don't cut the sides".components(separatedBy: " ")
check(!EnglishBoundary.safe(salonWords, cut: 2))
check(EnglishBoundary.safe(salonWords, cut: 3))
check(!EnglishBoundary.safe(salonWords, cut: 5))
check(!EnglishBoundary.safe(["please", "pay", "twenty", "dollars"], cut: 3))
check(!EnglishBoundary.safe(["use", "gel", "polish"], cut: 2))
check(!EnglishBoundary.safe(["my", "credit", "card"], cut: 2))
var salon = ClauseBuffer(latency: .balanced)
let request = "a little shorter but don't cut the sides"
check(salon.observe(request, seconds: 1, final: false).isEmpty)
check(salon.observe(request, seconds: 1.7, final: false).isEmpty)
check(salon.observe(request, seconds: 2.5, final: true) == [request])
_ = salon.observe(request, seconds: 1, final: false)
check(salon.observe(request, seconds: 3.6, final: false) == ["a little shorter"])
check(salon.following == "but don't cut the sides")
check(salon.observe(request, seconds: 4.2, final: true) == ["but don't cut the sides"])
var revised = ClauseBuffer(latency: .instant)
_ = revised.observe("take a left and turn", seconds: 1, final: false)
check(revised.observe("take a left and turn", seconds: 2, final: false) == ["take a left"])
check(revised.observe("please take a left and turn right", seconds: 3, final: true) == ["and turn right"])
let settings = EnglishSettings(phrases: "Lily, corner store")
check(settings.hints.contains("pedicure") && settings.hints.contains("Lily"))
check(settings.tokenHints(vocabulary: ["▁pe", "dic", "ure"]) == "▁pe dic ure")
var context = InterpreterContext()
let now = ContinuousClock.now
check(context.request(source: "I paid at the bank", following: "", time: now, useContext: true) == nil)
let contextual = context.request(source: "it was 20 dollars", following: "for the appointment", time: now, useContext: true)
check(contextual == "I paid at the bank ⟦it was 20 dollars⟧ for the appointment")
check(context.extract("Tôi đã trả ở ngân hàng ⟦giá là 20 đô la⟧ cho cuộc hẹn", for: "it was 20 dollars") == "giá là 20 đô la")
check(context.extract("⟦giá là 200 đô la⟧", for: "it was 20 dollars") == nil)
check(context.extract("Không có dấu phân cách", for: "next") == nil)
check(context.request(source: "next", following: "", time: now, useContext: true) == nil)
var expired = InterpreterContext()
_ = expired.request(source: "my old topic", following: "", time: now, useContext: true)
check(expired.request(source: "hello", following: "", time: now.advanced(by: .seconds(12)), useContext: true) == nil)
check(InterpreterContext.prepare("manicure and a penni cure") == "manicure and a pedicure")
check(InterpreterContext.prepare("a penni cure") == "a penni cure")
check(InterpreterContext.address("Bạn muốn gì?", source: "Do you want anything?", listener: .co) == "Cô muốn gì?")
check(InterpreterContext.address("Bạn bè của bạn", source: "Your friends", listener: .ong) == "Bạn bè của bạn")
check(InterpreterContext.spoken("Đi 5 km") == "Đi 5 ki lô mét")
var reserve = PlaybackReserve()
for _ in 0..<50 { reserve.observe(3) }
check(reserve.seconds <= 2.6 && reserve.seconds > 2.4)
for _ in 0..<50 { reserve.observe(0.01) }
check(reserve.seconds >= 0.65 && reserve.seconds < 0.7)
print("Passed adaptive English boundaries, salon and general vocabulary, context isolation, numbers, forms of address and playback reserve.")

let automatic = EnglishEngine.automatic
check(automatic.select(pacing: .accuracy, largeInstalled: true, appleInstalled: true) == .large)
check(automatic.select(pacing: .accuracy, largeInstalled: false, appleInstalled: true) == .apple)
check(automatic.select(pacing: .balanced, largeInstalled: false, appleInstalled: false) == .compact)
check(automatic.select(pacing: .instant, largeInstalled: true, appleInstalled: true) == .compact)
check(EnglishEngine.standard.select(pacing: .accuracy, largeInstalled: true, appleInstalled: true) == .compact)
check(EnglishEngine.apple.select(pacing: .accuracy, largeInstalled: true, appleInstalled: true) == .apple)
check(EnglishSettings().focus)
check(!EnglishBoundary.safe(["You", "don’t", "need", "an", "appointment"], cut: 3))
check(!EnglishBoundary.safe(["next", "Friday"], cut: 1))
check(!EnglishBoundary.safe(["please", "come", "at", "3", "p.m."], cut: 4))
check(!EnglishBoundary.safe(["no", "more", "than", "two"], cut: 2))
var precise = ClauseBuffer(latency: .accuracy)
for phrase in ["You can return the shoes but keep the receipt",
               "Please come back next Friday at five thirty",
               "The train is late so we should take the bus",
               "Please replace the card without closing my checking account"] {
    check(precise.observe(phrase, seconds: 1.5, final: false).isEmpty)
    check(precise.observe(phrase, seconds: 2.7, final: false).isEmpty)
    check(precise.observe(phrase, seconds: 3.0, final: true) == [phrase])
}
let nonstop = "We were walking around the lake when the rain started"
_ = precise.observe(nonstop, seconds: 1, final: false)
let firstPart = precise.observe(nonstop, seconds: 4.6, final: false)
check(!firstPart.isEmpty)
check((firstPart + precise.observe(nonstop, seconds: 5, final: true)).joined(separator: " ") == nonstop)
print("Passed accuracy mode, automatic installed-model selection, continuous speech and everyday requests.")

let vnWords: Set<String> = ["ai", "pin", "táo", "anh", "hoa", "mai", "pay", "kim"]
let names = SpokenNames(source: "Meet Jennifer at Starbucks and pay with Venmo.")
let namesCaption = names.caption("Gặp Jennifer ở starbucks và trả bằng venmo.")
check(namesCaption == "Gặp Jennifer ở Starbucks và trả bằng Venmo.")
let defaultVoiceSwitch = TranslationOptions().english.useEnglishVoice
check(defaultVoiceSwitch)
let fragments = names.parts(for: namesCaption, vietnamese: vnWords, useEnglishVoice: defaultVoiceSwitch)
let singleVoice = EnglishSettings(useEnglishVoice: false)
check(names.parts(for: namesCaption, vietnamese: vnWords, useEnglishVoice: singleVoice.useEnglishVoice).isEmpty)
check(names.caption(namesCaption) == namesCaption)
check(fragments.filter(\.english).map(\.text) == ["Jennifer", "Starbucks", "Venmo."])
check(fragments.filter { !$0.english }.map(\.text) == ["Gặp", "ở", "và trả bằng"])
check(SpokenNames(source: "starbucks?").literal == "Starbucks?")
check(SpokenNames(source: "Jennifer").acceptUnchanged(vietnamese: vnWords))
check(!SpokenNames(source: "Where do you live?").acceptUnchanged(vietnamese: vnWords))
check(!SpokenNames(source: "Open Door").acceptUnchanged(vietnamese: vnWords))
let fruit = SpokenNames(source: "I ate an apple.")
for enabled in [true, false] {
    check(fruit.parts(for: "Tôi đã ăn một quả táo.", vietnamese: vnWords, useEnglishVoice: enabled).isEmpty)
}
check(fruit.retryIfMissing(in: "Tôi đã ăn một quả táo.") == nil)
let payment = SpokenNames(source: "Can I pay with Apple Pay?")
check(payment.parts(for: "Thanh toán bằng Apple Pay?", vietnamese: vnWords, useEnglishVoice: true).last?.text == "Apple Pay?")
check(payment.retryIfMissing(in: "Thanh toán bằng Apple Pay?") == nil)
check(payment.retryIfMissing(in: "Thanh toán?")?.input == "Can I pay with ZQXAXZ?")
let lettersPlan = SpokenNames(source: "Who uses AI and UPS?")
check(lettersPlan.caption("Ai dùng AI và UPS?") == "Ai dùng AI và UPS?")
check(lettersPlan.parts(for: "Ai dùng AI và UPS?", vietnamese: vnWords, useEnglishVoice: false).isEmpty)
check(lettersPlan.parts(for: "Ai dùng AI và UPS?", vietnamese: vnWords, useEnglishVoice: true).filter(\.english).map(\.text)
    == ["A I", "U P S?"])
let retryName = SpokenNames(source: "Meet at Starbucks at 3").retryIfMissing(in: "Lúc 3")
check(retryName?.restore("Gặp tại ZQXAXZ lúc 3") == "Gặp tại Starbucks lúc 3")
for bad in ["Gặp lúc 3", "Gặp ZQXAXZ ZQXAXZ lúc 3", "Gặp ZQXAXZ lúc 4",
            "ZQXAXZ 3", "Meet at ZQXAXZ at 3"] {
    check(retryName?.restore(bad) == nil)
}
var mixedQueue = LiveClauses()
check(!mixedQueue.append(.init(text: namesCaption, time: clockStart, parts: fragments), now: clockStart))
check(!mixedQueue.append(.init(text: "Cảm ơn", time: clockStart), now: clockStart))
check(mixedQueue.take(combine: true).parts == fragments && mixedQueue.count == 1)
var join = VoiceJoin()
check(!join.append([0,0,0], part: fragments[0]))
check(join.append([Float](repeating: 0.1, count: 960), part: fragments[0]))
check(join.append([Float](repeating: 0.3, count: 960), part: fragments[1]))
check(join.samples.count == 2280 && join.samples.first == 0 && join.samples.last == 0)
check(join.samples[960..<1320].allSatisfy { $0 == 0 })
check(join.samples[1800] > 0.14 && join.samples[1800] < 0.16)
print("Passed both pronunciation settings, initials, caption protection, mixed queue and audio joins.")

// FillerFilter checks (pure hesitations stripped, meaningful words preserved).
check(FillerFilter.strip("Um, I want the red one.", language: .english) == "I want the red one.")
check(FillerFilter.strip("I want gel polish, um, and please cut them short.", language: .english) == "I want gel polish, and please cut them short.")
check(FillerFilter.strip("Um, uh, hmm.", language: .english).isEmpty)
check(FillerFilter.strip("Oh no, my card was declined.", language: .english) == "Oh no, my card was declined.")
check(FillerFilter.strip("I like this color very much.", language: .english) == "I like this color very much.")
check(FillerFilter.strip("Uh-huh, yes, please.", language: .english) == "Uh-huh, yes, please.")
check(FillerFilter.strip("Ừm, cho tôi hỏi cái này bao nhiêu?", language: .vietnamese) == "cho tôi hỏi cái này bao nhiêu?")
check(FillerFilter.strip("Cái này bao nhiêu tiền à?", language: .vietnamese) == "Cái này bao nhiêu tiền à?")
check(FillerFilter.strip("Ừ", language: .vietnamese) == "Ừ")
check(FillerFilter.strip("Ừm, ờm.", language: .vietnamese).isEmpty)
print("Passed FillerFilter checks.")

let ordinarySpeech = [Float](repeating: 0.25, count: 16384)
let absentVoice = [Float](repeating: 0, count: 16384)
check(ConversationMix.render(ordinarySpeech, absentVoice) == ordinarySpeech)
check(ConversationMix.render(ordinarySpeech, ordinarySpeech) == ordinarySpeech)
var competing = [Float](repeating: 0.125, count: 16384)
competing.replaceSubrange(2048..<4096, with: absentVoice.prefix(2048))
let guided = ConversationMix.render(ordinarySpeech, competing)
check(guided.count == ordinarySpeech.count && guided.first == 0.25 && guided.last == 0.25)
check(abs(guided[1000] - 0.15) < 0.00001)
check(guided[2048..<4096].allSatisfy { $0 == 0.25 })
print("Passed conversational audio preservation, missing voice, emphasis and edge checks.")

var evidence = OverlapConfirmation()
for _ in 0..<36000 {
    let onset = evidence.observe(true)
    let sustained = evidence.observe(true)
    let end = evidence.observe(false)
    let reply = evidence.observe(true)
    let pause = evidence.observe(false)
    check(!onset && sustained && !end && !reply && !pause)
}
print("Passed 180,000 overlap decisions, turn changes and brief replies.")
