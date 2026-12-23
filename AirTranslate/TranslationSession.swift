import SwiftUI
import AVFoundation

@MainActor
final class TranslationSession: ObservableObject {
    enum Phase: String {
        case ready = "Ready", connecting = "Connecting", translating = "Translating", error = "Error"
    }

    @Published private(set) var phase = Phase.ready
    @Published private(set) var connected = false
    @Published private(set) var message: LocalizedStringKey?
    @Published private(set) var caption = ""
    @Published private(set) var offline: OfflineInterpreter?

    var running: Bool { phase == .connecting || phase == .translating }

    private let audio = AudioManager()
    private var client: OpenAITranslationClient?
    private var capture: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var notice: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var lastPacket = ContinuousClock.now
    private var started: ContinuousClock.Instant?
    private var retries = 0

    init() {
        connected = audio.hasHeadphones
        audio.onRouteChange = { [weak self] connected in self?.connected = connected }
        audio.onFailure = { [weak self] failure in self?.fail(failure) }
    }

    func refreshRoute() { audio.checkRoute() }

    func toggle(_ options: TranslationOptions) {
        if running { stop(); return }
        caption = ""
        message = nil
        refreshRoute()
        guard connected else { fail(.headphones); return }
        let local = options.engine == .offline
        var credential: String?
        if local {
            guard ModelPack.installed else { fail(.models); return }
        } else {
            guard let key = try? KeychainHelper.read(), !key.isEmpty else { fail(.credentials); return }
            credential = key
        }

        phase = .connecting
        retries = 0
        capture = Task { [weak self] in
            let granted = await AVAudioApplication.requestRecordPermission()
            guard let self, !Task.isCancelled else { return }
            guard granted else {
                self.stop()
                self.phase = .error
                self.message = "Allow microphone access in iPhone Settings, then tap Start."
                return
            }
            do {
                let interpreter = local ? OfflineInterpreter(options: options, audio: self.audio) : nil
                try await interpreter?.prepare()
                try Task.checkCancellation()
                let packets = try self.audio.start(offline: local, speed: options.speed,
                    directed: local && options.language == .vietnamese && options.english.directed)
                UIApplication.shared.isIdleTimerDisabled = true
                if let interpreter {
                    interpreter.onFailure = { [weak self] error in self?.fail(error) }
                    interpreter.onSkipped = { [weak self] in self?.reportGap() }
                    interpreter.onCaption = { [weak self] text in
                        guard let self else { return }
                        self.caption = String((self.caption + (self.caption.isEmpty ? "" : " ") + text).suffix(1600))
                    }
                    self.offline = interpreter
                    try await interpreter.start()
                    try Task.checkCancellation()
                    self.phase = .translating
                } else if let credential {
                    self.connect(options, key: credential)
                }
                self.watchMicrophone()
                var expected: UInt64 = 0
                for try await packet in packets {
                    guard !Task.isCancelled else { return }
                    self.lastPacket = .now
                    if let interpreter {
                        try await interpreter.accept(packet.data, discontinuity: packet.number != expected)
                        expected = packet.number &+ 1
                    } else { self.client?.append(packet.data) }
                }
                if !Task.isCancelled { self.fail(.interrupted) }
            } catch {
                if !Task.isCancelled { self.fail(error as? StreamFailure ?? .microphone) }
            }
        }
    }

    private func reportGap() {
        guard running, notice == nil else { return }
        message = "Some speech was skipped to stay live."
        notice = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            self?.message = nil
            self?.notice = nil
        }
    }

    private func watchMicrophone() {
        lastPacket = .now
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard let self else { return }
                self.refreshRoute()
                guard self.running else { return }
                if self.lastPacket.duration(to: .now) > .seconds(4) {
                    self.fail(.interrupted)
                    return
                }
            }
        }
    }

    private func connect(_ options: TranslationOptions, key: String) {
        guard let service = options.service else { return }
        let socket = OpenAITranslationClient(service: service, key: key)
        client = socket
        socket.onEvent = { [weak self] event in
            guard let self else { return }
            switch event {
            case .ready:
                self.phase = .translating
                self.started = .now
                self.message = nil
            case .audio(let data): self.audio.play(data)
            case .caption(let text) where options.captions:
                self.caption = String((self.caption + text).suffix(1600))
            default: break
            }
        }
        socket.onFailure = { [weak self] failure in
            guard let self else { return }
            self.client = nil
            if let since = self.started, since.duration(to: .now) > .seconds(30) {
                self.retries = 0
            }
            self.started = nil
            guard failure == .network, self.retries < 5 else { self.fail(failure); return }
            self.audio.resetPlayback()
            self.phase = .connecting
            self.message = "Connection lost. Reconnecting…"
            if !self.caption.isEmpty && !self.caption.hasSuffix("\n") { self.caption += "\n" }
            let delay = 1 << self.retries
            self.retries += 1
            self.retry = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                self?.connect(options, key: key)
            }
        }
        socket.start()
    }

    private func stop() {
        capture?.cancel()
        retry?.cancel()
        notice?.cancel()
        notice = nil
        watchdog?.cancel()
        capture = nil
        retry = nil
        watchdog = nil
        client?.stop()
        client = nil
        offline?.stop()
        offline = nil
        if running { audio.stop() }
        started = nil
        UIApplication.shared.isIdleTimerDisabled = false
        phase = .ready
        message = nil
        caption = ""
        connected = audio.hasHeadphones
    }

    private func fail(_ reason: StreamFailure) {
        stop()
        phase = .error
        switch reason {
        case .englishModel: message = "Apple English is unavailable. Turn off Apple English in Settings or download it again."
        case .models: message = "Hold the gear for 1.5 seconds to set up or reinstall offline models."
        case .languagePack: message = "Check the English and Vietnamese downloads in Apple Translate."
        case .voice: message = "Download a voice for this language in iPhone Accessibility settings."
        case .hot: message = "iPhone needs to cool down. Try again later."
        case .headphones: message = "Put on your AirPods to start"
        case .microphone: message = "iPhone microphone unavailable. Check your audio connection."
        case .interrupted: message = "Audio interrupted. Tap Start to try again."
        case .credentials: message = "Hold the gear for 1.5 seconds to check your OpenAI API key."
        case .access: message = "Check model access or choose another engine in Settings."
        case .quota: message = "Check your OpenAI API billing and usage limits."
        case .network: message = "Check your internet connection and try again."
        case .invalidEvent, .rejected: message = "OpenAI could not translate. Check your settings and try again."
        }
    }
}
