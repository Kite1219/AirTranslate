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
    @State private var deletion: ExtraAsset?
    @State private var expanded = false

    init(downloads: EnglishDownloads) {
        self.downloads = downloads
    }

    var body: some View {
        Section {
            DisclosureGroup("English → Vietnamese", isExpanded: $expanded) {
                Group {
                    voice
                    listening
                    if #available(iOS 26.0, *) { recognition }
                    TextField("Names or terms, separated by commas", text: settings.$phrases, axis: .vertical)
                        .autocorrectionDisabled().lineLimit(1...3)
                    Text("Up to 15 hints for Balanced mode or Apple English. Stored on this iPhone.")
                        .font(.footnote).foregroundStyle(.secondary)
                }.disabled(downloads.running != nil)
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
            }
        } footer: {
            Text("Balanced uses nearby words for context. Instant favors shorter waits. Optional downloads need Wi-Fi only during setup.")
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
        Toggle("Directional microphone", isOn: settings.$directed)
        Text("Point the rear camera toward the speaker. Uses a directional microphone where supported.")
            .font(.footnote).foregroundStyle(.secondary)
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

    @available(iOS 26.0, *)
    @ViewBuilder private var recognition: some View {
        Toggle("Apple English", isOn: Binding(get: { settings.native }, set: { value in
            if value {
                downloads.fetch(.apple) { settings.native = true }
            } else { settings.native = false }
        }))
        Text("Uses Apple’s on-device speech model if available. Turning it on prepares English first.")
            .font(.footnote).foregroundStyle(.secondary)
    }
}
