import SwiftUI
import Translation

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    private var preferences = Preferences()
    @State private var replacement = ""
    @State private var hasKey = false
    @State private var keyError = false
    @State private var deleting = false
    @State private var setup = OfflineSetupState()
    @State private var extras = EnglishDownloads()
    private var busy: Bool { setup.installing || extras.running != nil }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Translate into", selection: preferences.$language) {
                        ForEach(Language.allCases, id: \.self) { language in
                            Text(verbatim: language.label).tag(language)
                        }
                    }
                    .disabled(busy)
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
                            if engine == .offline {
                                Text("Offline").tag(engine)
                            } else {
                                Text(verbatim: engine.rawValue).tag(engine)
                            }
                        }
                    }
                    .pickerStyle(.inline)
                    .disabled(busy)
                    if preferences.engine == .offline {
                        Picker("Speed", selection: preferences.$offlineSpeed) {
                            Text("Slow · 0.82×").tag(Speed.slow)
                            Text("Normal · 1.00×").tag(Speed.normal)
                            Text("Fast · 1.22×").tag(Speed.fast)
                        }
                    } else if preferences.engine == .live {
                        Picker("Speed", selection: preferences.$speed) {
                            Text("Slow").tag(Speed.slow)
                            Text("Normal").tag(Speed.normal)
                            Text("Fast").tag(Speed.fast)
                        }
                    }
                    if preferences.engine == .live {
                        Picker("Eagerness", selection: preferences.$eagerness) {
                            Text("Low").tag(Eagerness.low)
                            Text("Medium").tag(Eagerness.medium)
                            Text("High").tag(Eagerness.high)
                        }
                    }
                } footer: {
                    if preferences.engine == .offline {
                        Text("No key or internet needed after setup. Speak English for Vietnamese output, or Vietnamese for English output.")
                    } else if preferences.engine == .live {
                        Text("Speed changes the speaking prompt. Higher eagerness encourages earlier replies during pauses.")
                    } else {
                        Text("Recommended for continuous translation. The spoken language is detected automatically.")
                    }
                }

                if preferences.engine == .offline {
                    OfflineSetup(setup: setup)
                        .disabled(extras.running != nil)
                    if preferences.language == .vietnamese && setup.downloaded {
                        EnglishControls(downloads: extras)
                            .disabled(setup.installing)
                    }
                    Section {
                        Toggle("Adaptive catch-up", isOn: preferences.$adaptive)
                    } footer: {
                        Text("Speed controls the voice you hear. Turn off catch-up for a steady pace. When on, it can speed up the next phrase by 6% if speech backs up.")
                    }
                    Section {
                        Picker("Latency", selection: preferences.$latency) {
                            Text("Instant").tag(Latency.instant)
                            Text("Balanced").tag(Latency.balanced)
                        }
                        Picker("Noise suppression", selection: preferences.$cleanup) {
                            Text("Off").tag(Cleanup.off)
                            Text("Normal").tag(Cleanup.normal)
                            Text("Strong").tag(Cleanup.strong)
                            if preferences.language == .vietnamese || preferences.cleanup == .wind {
                                Text("Wind").tag(Cleanup.wind)
                            }
                        }
                    }
                } else {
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
                    .onAppear {
                        do { hasKey = try KeychainHelper.read() != nil } catch { keyError = true }
                    }
                }
            }
            .navigationTitle("Settings")
            .task { setup.languageReady = await OfflinePair.installed() }
            .translationTask(setup.translation) { session in
                await setup.prepare(session)
            }
            .onDisappear { setup.transfer?.cancel(); extras.task?.cancel() }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { save() }.disabled(busy)
                }
            }
            .onChange(of: preferences.engine) { _, engine in
                if engine == .offline { replacement = "" }
            }
            .interactiveDismissDisabled(!replacement.isEmpty || busy)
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
