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
    var languageReady = false
    var error: LocalizedStringKey?
    var received = 0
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

    func start() {
        installing = true
        error = nil
        received = 0
        transfer = Task {
            do {
                if !downloaded {
                    try await ModelPack.install { bytes in
                        Task { @MainActor in self.received = max(self.received, bytes) }
                    }
                    downloaded = true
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
}

struct OfflineSetup: View {
    let setup: OfflineSetupState
    @State private var confirmDelete = false

    var body: some View {
        Section {
            Label(LocalizedStringKey(setup.downloaded ? "Speech models installed" : "Speech models needed"),
                  systemImage: setup.downloaded ? "checkmark.circle.fill" : "arrow.down.circle")
            Label(LocalizedStringKey(setup.languageReady ? "Translation installed" : "Translation pack needed"),
                  systemImage: setup.languageReady ? "checkmark.circle.fill" : "globe")
            if setup.installing {
                if setup.translation == nil {
                    ProgressView(value: Double(setup.received), total: Double(max(1, ModelPack.downloadSize)))
                    Text(verbatim: "\(size(setup.received)) / \(size(ModelPack.downloadSize))")
                        .monospacedDigit().font(.footnote)
                    Button("Cancel", role: .cancel) { setup.transfer?.cancel() }
                } else {
                    HStack { ProgressView(); Text("Preparing Apple translation…") }
                }
            } else {
                if !setup.downloaded || !setup.languageReady {
                    Button("Set up offline") { setup.start() }
                }
                if setup.downloaded {
                    Button("Delete speech models", role: .destructive) { confirmDelete = true }
                }
            }
            if let error = setup.error { Text(error).foregroundStyle(.red) }
        } header: {
            Text("Offline models")
        } footer: {
            Text("Use Wi-Fi and keep Settings open. Speech models use 156 MB to download and 194 MB installed. Apple manages its language pack separately.")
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
