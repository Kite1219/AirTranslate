import AVFoundation
import Foundation

@MainActor
final class AudioManager {
    private let session = AVAudioSession.sharedInstance()
    private var engine: AVAudioEngine?
    private var playback: PlaybackQueue?
    private var input: MicrophoneStream?
    private var directionalMic: AVAudioSessionPortDescription?
    private var observers: [NSObjectProtocol] = []
    var onRouteChange: ((Bool) -> Void)?
    var onFailure: ((StreamFailure) -> Void)?

    var hasHeadphones: Bool {
        let outputs = session.currentRoute.outputs
        return !outputs.isEmpty && outputs.allSatisfy {
            [.bluetoothA2DP, .bluetoothLE, .headphones].contains($0.portType)
        }
    }

    private var usesPhoneMic: Bool {
        let inputs = session.currentRoute.inputs
        return inputs.count == 1 && inputs.first?.portType == .builtInMic
    }

    init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkRoute() }
        })
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
                                            object: nil, queue: .main) { [weak self] note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            if type == AVAudioSession.InterruptionType.began.rawValue {
                MainActor.assumeIsolated { self?.interrupt() }
            }
        })
        for name in [AVAudioSession.mediaServicesWereResetNotification,
                     AVAudioSession.mediaServicesWereLostNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.interrupt() }
            })
        }
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    private func interrupt() {
        guard engine != nil else { return }
        onFailure?(hasHeadphones ? .interrupted : .headphones)
    }

    func checkRoute() {
        onRouteChange?(hasHeadphones)
        guard engine != nil else { return }
        if !hasHeadphones { onFailure?(.headphones) }
        else if !usesPhoneMic { onFailure?(.microphone) }
    }

    func start(offline: Bool, speed: Speed, directed: Bool) throws -> AsyncThrowingStream<MicrophonePacket, Error> {
        guard hasHeadphones else { throw StreamFailure.headphones }
        try session.setCategory(.playAndRecord, mode: .default, options: [.allowBluetoothA2DP])
        try session.setPrefersInterruptionOnRouteDisconnect(true)
        try session.setActive(true)
        do {
            guard let mic = session.availableInputs?.first(where: { $0.portType == .builtInMic })
            else { throw StreamFailure.microphone }
            if directed, let rear = mic.dataSources?.first(where: {
                $0.orientation == .back && $0.supportedPolarPatterns?.contains(.cardioid) == true
            }) {
                do {
                    try rear.setPreferredPolarPattern(.cardioid)
                    try mic.setPreferredDataSource(rear)
                    directionalMic = mic
                } catch {
                    try? rear.setPreferredPolarPattern(nil)
                }
            }
            try session.setPreferredInput(mic)
            guard hasHeadphones else { throw StreamFailure.headphones }
            guard usesPhoneMic else { throw StreamFailure.microphone }

            let graph = AVAudioEngine()
            let source = try MicrophoneStream(node: graph.inputNode, offline: offline)
            let queue = try PlaybackQueue(engine: graph, rate: offline ? speed.playbackRate : 1) { [weak self] in
                self?.hasHeadphones == true && self?.usesPhoneMic == true
            }
            input = source
            playback = queue
            engine = graph
            source.install(on: graph.inputNode)
            graph.prepare()
            try graph.start()
            guard hasHeadphones else { throw StreamFailure.headphones }
            guard usesPhoneMic else { throw StreamFailure.microphone }
            return source.packets
        } catch {
            stop()
            throw error
        }
    }

    func play(_ pcm: Data) {
        guard let engine else { return }
        guard hasHeadphones else { onFailure?(.headphones); return }
        guard engine.isRunning, usesPhoneMic else { interrupt(); return }
        do { try playback?.enqueue(pcm) }
        catch { onFailure?(.interrupted) }
    }

    func resetPlayback() { playback?.reset() }

    var bufferedSeconds: Double { playback?.seconds ?? 0 }

    func play(_ samples: ArraySlice<Float>) throws {
        guard hasHeadphones else { throw StreamFailure.headphones }
        guard engine?.isRunning == true, usesPhoneMic, let playback else { throw StreamFailure.interrupted }
        try playback.enqueue(samples)
    }

    func stop() {
        let graph = engine
        engine = nil
        playback?.reset()
        playback = nil
        graph?.inputNode.removeTap(onBus: 0)
        graph?.stop()
        input?.finish()
        input = nil
        if let mic = directionalMic {
            try? mic.preferredDataSource?.setPreferredPolarPattern(nil)
            try? mic.setPreferredDataSource(nil)
            directionalMic = nil
        }
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }
}

struct MicrophonePacket {
    let data: Data
    let number: UInt64
}

/// Only the tap touches the converter and packet accumulator. The callback
/// consumes the borrowed input synchronously and never waits for the network.
private final class MicrophoneStream {
    private let converter: AVAudioConverter
    private let format: AVAudioFormat
    private var pcm: PCM
    private var nextNumber: UInt64 = 0
    private let offline: Bool
    private let pipe: (stream: AsyncThrowingStream<MicrophonePacket, Error>, continuation: AsyncThrowingStream<MicrophonePacket, Error>.Continuation)
    var packets: AsyncThrowingStream<MicrophonePacket, Error> { pipe.stream }

    init(node: AVAudioInputNode, offline: Bool) throws {
        self.offline = offline
        pcm = PCM(packetSize: offline ? 1024 : PCM.packetBytes)
        pipe = AsyncThrowingStream<MicrophonePacket, Error>.makeStream(bufferingPolicy: .bufferingNewest(offline ? 96 : 8))
        let source = node.outputFormat(forBus: 0)
        guard source.sampleRate > 0, source.channelCount > 0,
              let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: offline ? 16000 : Double(PCM.rate),
                                         channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: source, to: target)
        else { throw StreamFailure.microphone }
        self.converter = converter
        format = target
    }

    func install(on node: AVAudioInputNode) {
        node.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            self?.convert(buffer)
        }
    }

    private func convert(_ buffer: AVAudioPCMBuffer) {
        guard buffer.frameLength > 0 else { return }
        let frames = Double(buffer.frameLength) * format.sampleRate / converter.inputFormat.sampleRate
        guard buffer.format == converter.inputFormat,
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(ceil(frames)) + 64)
        else { finish(throwing: StreamFailure.microphone); return }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, state in
            if supplied { state.pointee = .noDataNow; return nil }
            supplied = true
            state.pointee = .haveData
            return buffer
        }
        guard status != .error, error == nil, let samples = output.int16ChannelData?[0]
        else { finish(throwing: StreamFailure.microphone); return }
        // All supported iPhones use little-endian Int16.
        let bytes = Data(bytes: samples, count: Int(output.frameLength) * MemoryLayout<Int16>.size)
        let sink = pipe.continuation
        pcm.append(bytes) { packet in
            let result = sink.yield(MicrophonePacket(data: packet, number: nextNumber))
            nextNumber &+= 1
            // Offline can reset the recognizer at a detected discontinuity.
            if case .dropped = result, !offline { sink.finish(throwing: StreamFailure.interrupted) }
        }
    }

    func finish(throwing error: Error? = nil) { pipe.continuation.finish(throwing: error) }
}
