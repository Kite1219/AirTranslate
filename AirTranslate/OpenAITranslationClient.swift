import Foundation

/// One socket per attempt. An independent reader and ordered writer keep the
/// microphone flowing throughout playback. No audio is retained for reconnect.
@MainActor
final class OpenAITranslationClient {
    private enum State { case starting, ready, closing, closed }
    private var state: State = .starting
    private let service: any TranslationService
    private let socket: URLSessionWebSocketTask
    private let session = URLSession(configuration: .ephemeral)
    private let outgoing = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingNewest(8))
    private var deadline: Task<Void, Never>?
    private var heartbeat: Task<Void, Never>?
    private var awaitingPong = false
    var onEvent: ((StreamEvent) -> Void)?
    var onFailure: ((StreamFailure) -> Void)?

    init(service: any TranslationService, key: String) {
        self.service = service
        var request = URLRequest(url: service.endpoint, timeoutInterval: 20)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let defaults = UserDefaults.standard
        let id = defaults.string(forKey: "safetyID") ?? UUID().uuidString
        defaults.set(id, forKey: "safetyID")
        request.setValue(id, forHTTPHeaderField: "OpenAI-Safety-Identifier")
        socket = session.webSocketTask(with: request)
    }

    func start() {
        socket.resume()
        armTimeout(seconds: 15)
        Task {
            do {
                // URLSession waits for the HTTP upgrade. Live requires session.start
                // first. Translation accepts session.update on open, then acknowledges it.
                try await send(service.configuration)
                while state != .closed {
                    let message = try await socket.receive()
                    let data: Data
                    switch message {
                    case .string(let text): data = Data(text.utf8)
                    case .data(let bytes): data = bytes
                    @unknown default: throw StreamFailure.invalidEvent
                    }
                    let event = try StreamEvent.decode(data, for: service)
                    switch (state, event) {
                    case (.starting, .ready):
                        deadline?.cancel()
                        state = .ready
                        startWriter()
                        startHeartbeat()
                        onEvent?(.ready)
                    case (.ready, .audio), (.ready, .caption):
                        onEvent?(event)
                    case (.closing, .closed):
                        finish()
                    case (_, .closed):
                        fail(.network)
                    default: break
                    }
                }
            } catch { handle(error) }
        }
    }

    func append(_ data: Data) {
        guard state == .ready else { return }
        // A blocked uplink must not accumulate minutes of stale speech.
        if case .dropped = outgoing.continuation.yield(data) { fail(.network) }
    }

    private func startWriter() {
        Task {
            do {
                for await packet in outgoing.stream {
                    guard state == .ready else { break }
                    try await send(["type": service.appendEvent, "audio": packet.base64EncodedString()])
                }
                if state == .closing { try await send(["type": "session.close"]) }
            } catch { handle(error) }
        }
    }

    private func send(_ object: [String: Any]) async throws {
        let bytes = try JSONSerialization.data(withJSONObject: object)
        try await socket.send(.string(String(decoding: bytes, as: UTF8.self)))
    }

    private func startHeartbeat() {
        heartbeat = Task {
            while state == .ready {
                do { try await Task.sleep(for: .seconds(8)) } catch { return }
                guard state == .ready else { return }
                guard !awaitingPong else { fail(.network); return }
                awaitingPong = true
                socket.sendPing { [weak self] error in
                    Task { @MainActor in
                        guard let self, self.state == .ready else { return }
                        self.awaitingPong = false
                        if error != nil { self.fail(.network) }
                    }
                }
            }
        }
    }

    private func armTimeout(seconds: Int) {
        deadline?.cancel()
        deadline = Task {
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            fail(.network)
        }
    }

    // Silence the device immediately. Let the writer finish its in-flight packet,
    // send session.close, and let the reader drain through session.closed.
    func stop() {
        onEvent = nil
        onFailure = nil
        guard state == .ready else { finish(); return }
        state = .closing
        heartbeat?.cancel()
        outgoing.continuation.finish()
        armTimeout(seconds: 15)
    }

    private func handle(_ error: Error) {
        if let failure = error as? StreamFailure { fail(failure); return }
        switch (socket.response as? HTTPURLResponse)?.statusCode {
        case 401: fail(.credentials)
        case 403, 404: fail(.access)
        case 400, 422: fail(.rejected)
        default: fail(.network)
        }
    }

    private func fail(_ failure: StreamFailure) {
        guard state != .closed else { return }
        let report = onFailure
        finish()
        report?(failure)
    }

    private func finish() {
        guard state != .closed else { return }
        state = .closed
        onEvent = nil
        onFailure = nil
        deadline?.cancel()
        heartbeat?.cancel()
        outgoing.continuation.finish()
        socket.cancel(with: .normalClosure, reason: nil)
        session.invalidateAndCancel()
    }
}
