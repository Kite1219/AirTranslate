import SwiftUI

@main
@MainActor
struct AirTranslateApp: App {
    @StateObject private var session = TranslationSession()

    var body: some Scene {
        WindowGroup {
            ContentView(session: session)
        }
    }
}

struct Preferences: DynamicProperty {
    @AppStorage("homeLanguage") var homeLanguage: Language =
        Bundle.main.preferredLocalizations.first == "vi" ? .vietnamese : .english
    @AppStorage("language") var language: Language = .vietnamese
    @AppStorage("engine") var engine: Engine = .offline
    @AppStorage("offlineSpeed") var offlineSpeed: Speed = .normal
    @AppStorage("latency") var latency: Latency = .balanced
    @AppStorage("englishPacing") var englishPacing: Latency = .accuracy
    @AppStorage("cleanup") var cleanup: Cleanup = .normal
    @AppStorage("adaptive") var adaptive = false
    @AppStorage("speed") var speed: Speed = .normal
    @AppStorage("eagerness") var eagerness: Eagerness = .medium
    @AppStorage("captions") var captions = true

    @AppStorage("vnVoice") var voice: VietnameseSpeaker = .automatic
    @AppStorage("useEnglishVoice") var useEnglishVoice = true
    @AppStorage("vnAddress") var listener: Listener = .automatic
    @AppStorage("isolateConversation") var focus = true
    @AppStorage("removeFillers") var removeFillers = true
    @AppStorage("englishRecognition") var englishEngine: EnglishEngine = .automatic
    @AppStorage("recognitionHints") var phrases = ""

    var options: TranslationOptions {
        TranslationOptions(language: language, engine: engine, speed: engine == .offline ? offlineSpeed : speed,
                           eagerness: eagerness, captions: captions,
                           latency: language == .vietnamese ? englishPacing : latency,
                           cleanup: cleanup, adaptive: adaptive,
                           english: EnglishSettings(voice: voice, useEnglishVoice: useEnglishVoice, listener: listener,
                                                    focus: focus, removeFillers: removeFillers, engine: englishEngine,
                                                    phrases: phrases))
    }
}
