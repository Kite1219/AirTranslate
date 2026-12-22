import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    private var preferences = Preferences()
    @State private var replacement = ""
    @State private var hasKey = false
    @State private var keyError = false
    @State private var deleting = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField(LocalizedStringKey(hasKey ? "Replace saved key" : "OpenAI API key"), text: $replacement)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .privacySensitive()
                    if hasKey {
                        Button("Remove saved key", role: .destructive) { deleting = true }
                    }
                } header: {
                    Text("OpenAI API key")
                } footer: {
                    Text("Saved in this iPhone’s Keychain. Audio goes directly to OpenAI and uses paid API minutes.")
                }

                Section {
                    Picker("Translate into", selection: preferences.$language) {
                        ForEach(Language.allCases, id: \.self) { language in
                            Text(verbatim: language.label).tag(language)
                        }
                    }
                    Toggle("Show live captions", isOn: preferences.$captions)
                }

                Section("Home screen text") {
                    Picker("Home screen text", selection: preferences.$homeLanguage) {
                        Text(verbatim: "Tiếng Việt (VN)").tag(Language.vietnamese)
                        Text(verbatim: "English (EN)").tag(Language.english)
                    }
                    .pickerStyle(.segmented)
                }

                Section {
                    Picker("Engine", selection: preferences.$engine) {
                        ForEach(Engine.allCases, id: \.self) { engine in
                            Text(verbatim: engine.rawValue).tag(engine)
                        }
                    }
                    .pickerStyle(.inline)
                    if preferences.engine == .live {
                        Picker("Speed", selection: preferences.$speed) {
                            Text("Slow").tag(Speed.slow)
                            Text("Normal").tag(Speed.normal)
                            Text("Fast").tag(Speed.fast)
                        }
                        Picker("Eagerness", selection: preferences.$eagerness) {
                            Text("Low").tag(Eagerness.low)
                            Text("Medium").tag(Eagerness.medium)
                            Text("High").tag(Eagerness.high)
                        }
                    }
                } footer: {
                    if preferences.engine == .live {
                        Text("Speed changes the speaking prompt. Higher eagerness encourages earlier replies during pauses.")
                    } else {
                        Text("Recommended for continuous translation. The spoken language is detected automatically.")
                    }
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { save() }
                }
            }
            .onAppear {
                do { hasKey = try KeychainHelper.read() != nil } catch { keyError = true }
            }
            .interactiveDismissDisabled(!replacement.isEmpty)
            .confirmationDialog("Remove the API key from this iPhone?", isPresented: $deleting) {
                Button("Remove saved key", role: .destructive) {
                    do {
                        try KeychainHelper.delete()
                        replacement = ""
                        hasKey = false
                    } catch { keyError = true }
                }
            }
            .alert("Check your API key and unlock the iPhone, then try again.", isPresented: $keyError) {
                Button("OK", role: .cancel) {}
            }
        }
    }

    private func save() {
        let key = replacement.trimmingCharacters(in: .whitespacesAndNewlines)
        if !replacement.isEmpty {
            guard !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }) else {
                keyError = true
                return
            }
            do { try KeychainHelper.save(key) }
            catch { keyError = true; return }
        }
        replacement = ""
        dismiss()
    }
}
