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
    @AppStorage("engine") var engine: Engine = .translate
    @AppStorage("speed") var speed: Speed = .normal
    @AppStorage("eagerness") var eagerness: Eagerness = .medium
    @AppStorage("captions") var captions = true

    var options: TranslationOptions {
        TranslationOptions(language: language, engine: engine, speed: speed,
                           eagerness: eagerness, captions: captions)
    }
}
