import SwiftUI

struct ContentView: View {
    @ObservedObject var session: TranslationSession
    init(session: TranslationSession) { self.session = session }
    private var preferences = Preferences()
    @Environment(\.scenePhase) private var scene
    @ObservedObject private var shortcut = ShortcutRequest.shared
    @State private var showSettings = false
    @State private var holding = false
    @State private var taps = 0

    private let green = Color(red: 0.02, green: 0.43, blue: 0.30)
    private let red = Color(red: 0.76, green: 0.14, blue: 0.19)
    private var actionColor: Color { session.running ? red : green }

    var body: some View {
        GeometryReader { area in
            ScrollView {
                VStack(spacing: 18) {
                    header
                    status
                    Spacer(minLength: 0)
                    VStack(spacing: 5) {
                        Text("Translate into")
                            .font(.headline).foregroundStyle(.secondary)
                        Text(verbatim: preferences.language.label)
                            .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    }
                    if let message = session.message {
                        Text(message)
                            .font(.title3.bold()).multilineTextAlignment(.center)
                            .foregroundStyle(.primary).accessibilityAddTraits(.isHeader)
                    }
                    action(size: min(258, area.size.width - 88, max(204, area.size.height * 0.32)))
                        .padding(.vertical, 14)
                    Spacer(minLength: 0)
                    if preferences.captions {
                        captions(height: max(140, area.size.height * 0.235))
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
                .frame(minHeight: area.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .environment(\.locale, Locale(identifier: preferences.homeLanguage.rawValue))
        .background(Color(uiColor: .systemGroupedBackground))
        .background {
            if #unavailable(iOS 26.0) {
                if let run = session.offline { OfflineHost(run: run).id(run.id) }
            }
        }
        .onChange(of: scene, initial: true) { _, phase in
            if phase == .active {
                session.refreshRoute()
                handleShortcut()
            }
        }
        .onChange(of: shortcut.pending, initial: true) { _, _ in
            handleShortcut()
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sensoryFeedback(.impact(weight: .medium), trigger: taps)
    }

    private func handleShortcut() {
        guard scene == .active, shortcut.pending else { return }
        shortcut.pending = false
        guard !session.running, !showSettings else { return }
        var options = preferences.options
        options.engine = .offline
        options.speed = preferences.offlineSpeed
        preferences.engine = .offline
        session.toggle(options)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "waveform")
                .font(.title3.bold()).foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(green, in: RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)
            Text(verbatim: "Eng2Viet Live")
                .font(.system(.title2, design: .rounded, weight: .bold))
                .lineLimit(1).minimumScaleFactor(0.7)
            Spacer()
            Image(systemName: "gearshape")
                .font(.title2).frame(width: 46, height: 46)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: Circle())
                .overlay {
                    Circle().trim(from: 0, to: holding ? 1 : 0)
                        .stroke(green, lineWidth: 3).rotationEffect(.degrees(-90))
                        .animation(holding ? .linear(duration: 1.5) : nil, value: holding)
                }
                .contentShape(Circle())
                .onLongPressGesture(minimumDuration: 1.5) {
                    guard !session.running else { return }
                    taps += 1
                    showSettings = true
                } onPressingChanged: { pressing in holding = pressing }
                .disabled(session.running)
                .opacity(session.running ? 0.4 : 1)
                .accessibilityIdentifier("settingsGear")
                .accessibilityLabel("Settings")
                .accessibilityHint("Touch and hold for 1.5 seconds while stopped.")
                .accessibilityAddTraits(.isButton)
        }
    }

    private var status: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                headphoneState
                Divider().frame(height: 20)
                connectionState
            }.fixedSize()
            VStack(spacing: 8) { headphoneState; connectionState }
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 26))
        .accessibilityElement(children: .combine)
    }

    private var headphoneState: some View {
        Label {
            Text(LocalizedStringKey(session.connected ? "Connected" : "Not Connected"))
        } icon: {
            Image(systemName: "headphones")
                .foregroundStyle(session.connected ? Color.green : Color.orange)
        }
        .accessibilityLabel(LocalizedStringKey(session.connected ? "Headphones connected" : "Headphones not connected"))
    }

    private var connectionState: some View {
        HStack(spacing: 7) {
            if preferences.engine == .offline {
                Text("Offline")
            } else {
                Image(systemName: "cloud").accessibilityLabel("OpenAI")
            }
            if session.phase == .connecting {
                ProgressView().controlSize(.small)
            } else {
                Circle().fill(session.phase == .error ? Color.red : Color.green)
                    .frame(width: 10, height: 10)
            }
            Text(LocalizedStringKey(session.phase.rawValue))
        }
    }

    private func action(size: CGFloat) -> some View {
        Button {
            taps += 1
            session.toggle(preferences.options)
        } label: {
            VStack(spacing: 10) {
                Image(systemName: session.running ? "stop.fill" : "mic.fill")
                    .font(.system(size: 52, weight: .medium))
                Text(LocalizedStringKey(session.running ? "Stop" : "Start\nTranslating"))
                    .font(.system(.title, design: .rounded, weight: .bold))
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.6)
                    .lineLimit(2)
            }
            .foregroundStyle(.white)
            .padding(22).frame(width: size, height: size)
            .background(actionColor, in: Circle())
            .overlay(Circle().stroke(actionColor.opacity(0.14), lineWidth: 12).padding(-6))
            .overlay(Circle().stroke(actionColor.opacity(0.07), lineWidth: 10).padding(-17))
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(LocalizedStringKey(session.running ? "Stop" : "Start Translating"))
    }

    private func captions(height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Live captions", systemImage: "captions.bubble")
                .font(.headline).foregroundStyle(.secondary)
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if session.caption.isEmpty {
                            Text(LocalizedStringKey(session.running ? "Waiting for speech…" : "Set the iPhone down and tap Start."))
                                .foregroundStyle(.secondary)
                        } else {
                            Text(verbatim: session.caption)
                        }
                        Color.clear.frame(height: 1).id("tail")
                    }
                    .font(.title2.weight(.medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onChange(of: session.caption) { _, _ in reader.scrollTo("tail", anchor: .bottom) }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .topLeading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 24))
    }
}
