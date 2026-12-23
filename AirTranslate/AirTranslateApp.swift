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
    @AppStorage("cleanup") var cleanup: Cleanup = .normal
    @AppStorage("adaptive") var adaptive = false
    @AppStorage("speed") var speed: Speed = .normal
    @AppStorage("eagerness") var eagerness: Eagerness = .medium
    @AppStorage("captions") var captions = true

    var options: TranslationOptions {
        TranslationOptions(language: language, engine: engine, speed: engine == .offline ? offlineSpeed : speed,
                           eagerness: eagerness, captions: captions, latency: latency, cleanup: cleanup, adaptive: adaptive)
    }
}
