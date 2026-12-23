import AVFoundation
import Foundation

/// Schedule contiguous mono buffers on the mixer. Prime at startup and after
/// an underrun, never between normal deltas. The timer releases short tails.
@MainActor
final class PlaybackQueue {
    private let node = AVAudioPlayerNode()
    private let format: AVAudioFormat
    private weak var engine: AVAudioEngine?
    private let canPlay: () -> Bool
    private var queued = 0
    private var generation = 0
    private var timer: Task<Void, Never>?
    private var tempo: AVAudioUnitTimePitch?
    var seconds: Double { Double(queued) / format.sampleRate }

    init(engine: AVAudioEngine, adaptive: Bool, canPlay: @escaping () -> Bool) throws {
        self.canPlay = canPlay
        guard let mono = AVAudioFormat(standardFormatWithSampleRate: Double(PCM.rate), channels: 1)
        else { throw StreamFailure.interrupted }
        format = mono
        self.engine = engine
        engine.attach(node)
        if adaptive {
            let unit = AVAudioUnitTimePitch()
            engine.attach(unit)
            engine.connect(node, to: unit, format: mono)
            engine.connect(unit, to: engine.mainMixerNode, format: mono)
            tempo = unit
        } else {
            engine.connect(node, to: engine.mainMixerNode, format: mono)
        }
    }

    func adjust(waiting: Int, remaining: Double) {
        guard let tempo else { return }
        tempo.rate = PlaybackPace.next(current: tempo.rate, waiting: waiting,
                                       buffered: seconds + remaining, adaptive: true)
    }

    func enqueue(_ samples: ArraySlice<Float>) throws {
        let frames = samples.count
        guard frames > 0 else { return }
        guard queued + frames <= PCM.rate * 5,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let channel = buffer.floatChannelData?[0] else { throw StreamFailure.interrupted }
        buffer.frameLength = AVAudioFrameCount(frames)
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: frames) }
        schedule(buffer, frames: frames)
    }

    func enqueue(_ data: Data) throws {
        let frames = data.count / 2
        guard frames > 0 else { return }
        guard queued + frames <= PCM.rate * 5,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let channel = buffer.floatChannelData?[0] else { throw StreamFailure.interrupted }
        buffer.frameLength = AVAudioFrameCount(frames)
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            for i in 0..<frames {
                let sample = bytes.loadUnaligned(fromByteOffset: i * 2, as: Int16.self)
                channel[i] = Float(Int16(littleEndian: sample)) / 32768
            }
        }

        schedule(buffer, frames: frames)
    }

    private func schedule(_ buffer: AVAudioPCMBuffer, frames: Int) {
        queued += frames
        let ticket = generation
        node.scheduleBuffer(buffer, completionCallbackType: .dataRendered) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == ticket else { return }
                self.queued -= frames
                if self.queued == 0 { self.node.pause() }
            }
        }
        guard !node.isPlaying else { return }
        if queued >= PCM.rate * 12 / 100 {
            play()
        } else if timer == nil {
            timer = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                self?.play()
            }
        }
    }

    private func play() {
        timer?.cancel()
        timer = nil
        guard queued > 0, engine?.isRunning == true, canPlay() else { return }
        node.play()
    }

    func reset() {
        generation += 1
        timer?.cancel()
        timer = nil
        node.stop()
        queued = 0
    }
}
