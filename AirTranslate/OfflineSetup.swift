import SwiftUI
import Translation

enum OfflinePair {
    static let english = Locale.Language(identifier: "en")
    static let vietnamese = Locale.Language(identifier: "vi")

    static func installed() async -> Bool {
        let availability = LanguageAvailability()
        guard await availability.status(from: english, to: vietnamese) == .installed else { return false }
        return await availability.status(from: vietnamese, to: english) == .installed
    }
}

@MainActor @Observable
final class OfflineSetupState {
    var downloaded = ModelPack.installed
    var highAccuracy = ModelPack.accuracyInstalled
    var languageReady = false
    var error: LocalizedStringKey?
    var received = 0
    var expected = 0
    var extracting = false
    var upgrading = false
    var installing = false
    var transfer: Task<Void, Never>?
    var translation: Translation.TranslationSession.Configuration?

    func prepare(_ session: Translation.TranslationSession) async {
        do {
            try await session.prepareTranslation()
            languageReady = await OfflinePair.installed()
            if !languageReady { error = "Check the English and Vietnamese downloads in Apple Translate." }
        } catch {
            self.error = "Check the English and Vietnamese downloads in Apple Translate."
        }
        translation = nil
        installing = false
    }

    func start(english: Bool) {
        guard !installing else { return }
        installing = true
        error = nil
        received = 0
        extracting = false
        upgrading = downloaded && english && !highAccuracy
        expected = (downloaded ? 0 : ModelPack.downloadSize) + (english && !highAccuracy ? ModelPack.accuracySize : 0)
        let offset = downloaded ? 0 : ModelPack.downloadSize
        transfer = Task {
            do {
                if !downloaded {
                    try await ModelPack.install { bytes in
                        Task { @MainActor in self.progress(bytes) }
                    }
                    downloaded = true
                }
                try Task.checkCancellation()
                if english && !highAccuracy {
                    upgrading = true
                    try await ModelPack.install(accuracy: true) { bytes in
                        Task { @MainActor in self.progress(offset + bytes) }
                    }
                    highAccuracy = true
                }
                try Task.checkCancellation()
                languageReady = await OfflinePair.installed()
                if !languageReady {
                    translation = .init(source: OfflinePair.english, target: OfflinePair.vietnamese)
                    return
                }
            } catch {
                if !Task.isCancelled { self.error = "Setup failed. Check Wi-Fi and free space, then try again." }
            }
            installing = false
        }
    }

    private func progress(_ bytes: Int) {
        guard installing else { return }
        received = max(received, min(expected, bytes))
        extracting = received >= expected
    }
}

struct OfflineSetup: View {
    let setup: OfflineSetupState
    let english: Bool
    @State private var confirmDelete = false
    @State private var removeAccuracy = false

    var body: some View {
        Section {
            Label(LocalizedStringKey(setup.downloaded ? "Speech models installed" : "Speech models needed"),
                  systemImage: setup.downloaded ? "checkmark.circle.fill" : "arrow.down.circle")
            Label(LocalizedStringKey(setup.languageReady ? "Translation installed" : "Translation pack needed"),
                  systemImage: setup.languageReady ? "checkmark.circle.fill" : "globe")
            if english && setup.highAccuracy {
                Label("High-accuracy English installed", systemImage: "checkmark.circle.fill")
            }
            if setup.installing {
                if setup.translation == nil {
                    if setup.extracting {
                        HStack { ProgressView(); Text("Checking and installing models…") }
                    } else {
                        if setup.upgrading { Text("Downloading high-accuracy English…") }
                        ProgressView(value: Double(setup.received), total: Double(max(1, setup.expected)))
                        Text(verbatim: "\(size(setup.received)) / \(size(setup.expected))")
                            .monospacedDigit().font(.footnote)
                    }
                    Button("Cancel", role: .cancel) { setup.transfer?.cancel() }
                } else {
                    HStack { ProgressView(); Text("Preparing Apple translation…") }
                }
            } else {
                if !setup.downloaded || !setup.languageReady {
                    Button("Set up offline") { setup.start(english: english) }
                } else if english && !setup.highAccuracy {
                    Button("Download high-accuracy English") { setup.start(english: true) }
                }
                if setup.downloaded || setup.highAccuracy {
                    DisclosureGroup("Manage downloads") {
                        if setup.highAccuracy {
                            Button("Remove high-accuracy English", role: .destructive) { removeAccuracy = true }
                        }
                        if setup.downloaded {
                            Button("Delete speech models", role: .destructive) { confirmDelete = true }
                        }
                    }
                }
            }
            if let error = setup.error { Text(error).foregroundStyle(.red) }
        } header: {
            Text("Offline models")
        } footer: {
            if english && !setup.highAccuracy {
                Text("Use Wi-Fi and keep Settings open. High-accuracy English is included in setup.")
                Text(verbatim: size(ModelPack.accuracySize + (setup.downloaded ? 0 : ModelPack.downloadSize)))
            } else {
                Text("Apple manages its translation languages separately.")
            }
        }
        .confirmationDialog("Remove high-accuracy English?", isPresented: $removeAccuracy) {
            Button("Remove", role: .destructive) {
                do {
                    try FileManager.default.removeItem(at: ModelPack.accuracyFolder)
                    setup.highAccuracy = false
                    setup.error = nil
                } catch { setup.error = "Could not remove the models." }
            }
        }
        .confirmationDialog("Delete offline speech models?", isPresented: $confirmDelete) {
            Button("Delete speech models", role: .destructive) {
                do {
                    try FileManager.default.removeItem(at: ModelPack.folder)
                    setup.downloaded = false
                    setup.error = nil
                } catch { setup.error = "Could not remove the models." }
            }
        }
    }

    private func size(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}
