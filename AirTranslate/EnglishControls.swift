import SwiftUI

@MainActor @Observable
final class EnglishDownloads {
    enum Job { case regional, focus, apple }
    var running: Job?
    var written = 0
    var voices = ExtraAsset.voices.installed
    var focus = ExtraAsset.speaker.installed
    var failure = false
    var task: Task<Void, Never>?

    func fetch(_ job: Job, ready: @escaping @MainActor () -> Void) {
        guard running == nil else { return }
        failure = false
        running = job
        written = 0
        task = Task {
            defer { running = nil; task = nil }
            do {
                if job == .apple {
                    if #available(iOS 26.0, *) { try await NativeEnglish.install() }
                    else { throw StreamFailure.englishModel }
                } else {
                    let asset: ExtraAsset = job == .focus ? .speaker : .voices
                    try await asset.install { bytes in
                        Task { @MainActor in
                            if self.running == job { self.written = max(self.written, min(bytes, asset.bytes)) }
                        }
                    }
                    voices = ExtraAsset.voices.installed
                    focus = ExtraAsset.speaker.installed
                }
                try Task.checkCancellation()
                ready()
            } catch {
                if !Task.isCancelled { failure = true }
            }
        }
    }

    func remove(_ asset: ExtraAsset) {
        do {
            try FileManager.default.removeItem(at: asset.location)
            voices = ExtraAsset.voices.installed
            focus = ExtraAsset.speaker.installed
        } catch { failure = true }
    }
}

struct EnglishControls: View {
    private var settings = Preferences()
    let downloads: EnglishDownloads
    let ready: Bool
    private var english: Bool { settings.language == .vietnamese }
    @State private var deletion: ExtraAsset?
    @State private var expanded = false

    init(downloads: EnglishDownloads, ready: Bool) {
        self.downloads = downloads
        self.ready = ready
    }

    var body: some View {
        if english {
            Section {
                if ready { voice.disabled(downloads.running != nil) }
                Toggle("Use an English voice for English words", isOn: settings.$useEnglishVoice)
                    .accessibilityIdentifier("useEnglishVoice")
            } footer: {
                Text("Turn off to hear the Vietnamese voice read everything, including names like Starbucks. Captions stay the same.")
            }
        }
        Section {
            DisclosureGroup("Advanced settings", isExpanded: $expanded) {
                Group {
                    pacing
                    if english && ready {
                        recognition
                        listening
                        TextField("Names or terms, separated by commas", text: settings.$phrases, axis: .vertical)
                            .autocorrectionDisabled().lineLimit(1...3)
                        Text("Up to 15 hints for standard or Apple English. Stored on this iPhone.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }.disabled(downloads.running != nil)
            }
            if let job = downloads.running {
                if job == .apple {
                    HStack { ProgressView(); Text("Preparing Apple English…") }
                } else {
                    let asset: ExtraAsset = job == .focus ? .speaker : .voices
                    ProgressView(value: Double(downloads.written), total: Double(asset.bytes))
                    Text(verbatim: "\(downloads.written / 1_000_000) / \(asset.bytes / 1_000_000) MB")
                        .font(.footnote).monospacedDigit()
                }
                Button("Cancel", role: .cancel) { downloads.task?.cancel() }
            }
            if downloads.failure {
                Text("Check Wi-Fi, storage and device language support, then try again.")
                    .foregroundStyle(.red)
            }
        } footer: {
            if english {
                Text("Set the phone down anywhere nearby. Everyone can speak in turn. No aiming or voice training needed.")
            }
        }
        .confirmationDialog("Remove this download?", isPresented: Binding(
            get: { deletion != nil }, set: { if !$0 { deletion = nil } }
        ), presenting: deletion) { asset in
            Button("Remove", role: .destructive) {
                downloads.remove(asset)
                if !downloads.voices { settings.voice = .automatic }
                if !downloads.focus { settings.focus = false }
            }
        }
    }

    @ViewBuilder private var pacing: some View {
        Picker("Latency", selection: english ? settings.$englishPacing : settings.$latency) {
            if english { Text("Accuracy first").tag(Latency.accuracy) }
            Text("Balanced").tag(Latency.balanced)
            Text("Instant").tag(Latency.instant)
        }
        Picker("Noise suppression", selection: settings.$cleanup) {
            Text("Off").tag(Cleanup.off)
            Text("Normal").tag(Cleanup.normal)
            Text("Strong").tag(Cleanup.strong)
            if english || settings.cleanup == .wind { Text("Wind").tag(Cleanup.wind) }
        }
        Toggle("Adaptive catch-up", isOn: settings.$adaptive)
        Text("Speed controls the voice you hear. Turn off catch-up for a steady pace. When on, it can speed up the next phrase by 6% if speech backs up.")
            .font(.footnote).foregroundStyle(.secondary)
    }

    @ViewBuilder private var voice: some View {
        Picker("Vietnamese voice", selection: settings.$voice) {
            Text("Automatic").tag(VietnameseSpeaker.automatic)
            Text("Piper · VAIS").tag(VietnameseSpeaker.compact)
            if downloads.voices {
                Text("Yến Nhi · South").tag(VietnameseSpeaker.yenNhi)
                Text("Ngọc Lan · North").tag(VietnameseSpeaker.ngocLan)
                Text("Minh Anh · North").tag(VietnameseSpeaker.minhAnh)
                Text("Quang Huy · North").tag(VietnameseSpeaker.quangHuy)
                Text("Thu Hà · North").tag(VietnameseSpeaker.thuHa)
            }
        }
        if !downloads.voices {
            Button("Download 5 regional voices · 77 MB") {
                downloads.fetch(.regional) { settings.voice = .yenNhi }
            }
        } else {
            Button("Remove regional voices", role: .destructive) { deletion = .voices }
        }
        Picker("How to address the listener", selection: settings.$listener) {
            Text("Automatic").tag(Listener.automatic)
            ForEach(Listener.allCases.filter { $0 != .automatic }, id: \.self) { item in
                Text(verbatim: item.rawValue.capitalized).tag(item)
            }
        }
    }

    @ViewBuilder private var listening: some View {
        if downloads.focus {
            Toggle("Focus on first speaker", isOn: settings.$focus)
            Button("Remove speaker model", role: .destructive) { deletion = .speaker }
        } else {
            Button("Download speaker focus · 27 MB") {
                downloads.fetch(.focus) { settings.focus = false }
            }
        }
        Text("Focus learns the first clear voice for this session. It adds about two seconds and can miss replies. Stop and restart for a new speaker.")
            .font(.footnote).foregroundStyle(.secondary)
    }

    @ViewBuilder private var recognition: some View {
        Picker("English recognition", selection: Binding<EnglishEngine>(get: { settings.englishEngine }, set: { value in
            if value == .apple {
                downloads.fetch(.apple) { settings.englishEngine = .apple }
            } else { settings.englishEngine = value }
        })) {
            Text("Automatic").tag(EnglishEngine.automatic)
            if #available(iOS 26.0, *) { Text("Apple English").tag(EnglishEngine.apple) }
            Text("Standard").tag(EnglishEngine.standard)
        }
        Text("Automatic uses the high-accuracy download first, then installed Apple English or Standard. Instant uses Standard in Automatic mode.")
            .font(.footnote).foregroundStyle(.secondary)
    }
}
