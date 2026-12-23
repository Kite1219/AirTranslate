import AppIntents
import SwiftUI

/// A pending launch survives a cold start until ContentView is active.
/// Never record from a background intent or toggle a running session off.
@MainActor
final class ShortcutRequest: ObservableObject {
    static let shared = ShortcutRequest()
    @Published var pending = false
}

struct StartOfflineTranslation: AppIntent {
    static var title: LocalizedStringResource = "Start Offline Translation"
    static var openAppWhenRun: Bool { true }
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @MainActor
    func perform() async throws -> some IntentResult {
        ShortcutRequest.shared.pending = true
        return .result()
    }
}

struct AirTranslateShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartOfflineTranslation(),
                    phrases: ["Start offline translation with \(.applicationName)"],
                    shortTitle: "Start Offline Translation",
                    systemImageName: "waveform")
    }
}
