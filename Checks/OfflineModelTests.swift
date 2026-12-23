import XCTest
import AVFoundation
@testable import AirTranslate

final class OfflineModelTests: XCTestCase {
    func testInstallAndRunBothDirections() async throws {
        let fixtures = try XCTUnwrap(Bundle(for: Self.self).resourceURL).appending(path: "OfflineFixtures")
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertEqual(ModelPack.manifest.count, 7)
        for pack in ModelPack.manifest {
            let name = URL(fileURLWithPath: pack.path).lastPathComponent
            try pack.unpack(fixtures.appending(path: name), into: folder)
        }
        try await ModelPack.verify(in: folder)
        let en = try recognize(.vietnamese, sample: fixtures.appending(path: "en.wav"), folder: folder)
        XCTAssertTrue(en.contains("yellow"), en)
        XCTAssertEqual(en.components(separatedBy: "yellow").count, 2)
        let vi = try recognize(.english, sample: fixtures.appending(path: "vi.wav"), folder: folder)
        XCTAssertTrue(vi.contains("gạo"), vi)
        let voice = try VietnameseVoice(folder: folder)
        let audio = try XCTUnwrap(voice.synthesize("Giá của nó là 20 đô la."))
        XCTAssertGreaterThan(audio.count, 12000)
        XCTAssertTrue(audio.allSatisfy(\.isFinite))
        XCTAssertTrue(audio.contains { abs($0) > 0.01 })
        let plan = SpokenNames(source: "Meet at Starbucks.")
        let caption = plan.caption("Hẹn gặp ở Starbucks.")
        let plain = plan.parts(for: caption, vietnamese: voice.vocabulary, useEnglishVoice: false)
        XCTAssertTrue(plain.isEmpty)
        let single = try XCTUnwrap(voice.synthesize(caption))
        XCTAssertTrue(single.contains { abs($0) > 0.01 })
        let parts = plan.parts(for: caption, vietnamese: voice.vocabulary, useEnglishVoice: true)
        XCTAssertEqual(parts.map(\.english), [false, true])
        let english = try NameVoice()
        var audioJoin = VoiceJoin()
        for part in parts {
            let samples = part.english
                ? english.audio(part.text, speaker: .compact, multiplier: 1, useSystemForUnknown: true)
                : voice.synthesize(part.text)
            XCTAssertTrue(audioJoin.append(try XCTUnwrap(samples), part: part))
        }
        XCTAssertGreaterThan(audioJoin.samples.count, 12000)
        XCTAssertTrue(audioJoin.samples.allSatisfy(\.isFinite))
        try Data([0, 1]).write(to: folder.appending(path: "silero.onnx"))
        do {
            try await ModelPack.verify(in: folder)
            XCTFail("Damaged files were accepted")
        } catch StreamFailure.models {}
    }

    private func recognize(_ target: Language, sample: URL, folder: URL) throws -> String {
        let file = try AVAudioFile(forReading: sample)
        XCTAssertEqual(file.processingFormat.sampleRate, 16000)
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                 frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: pcm)
        let channel = try XCTUnwrap(pcm.floatChannelData?[0])
        let model = try SpeechFrontEnd(options: TranslationOptions(language: target), folder: folder)
        let zero = [Float](repeating: 0, count: 512)
        for _ in 0..<40 { XCTAssertTrue(try model.accept(samples: zero).isEmpty) }
        var phrases = [String]()
        var samples = Array(UnsafeBufferPointer(start: channel, count: Int(pcm.frameLength)))
        samples.append(contentsOf: repeatElement(Float(0), count: 24000))
        for offset in stride(from: 0, through: samples.count - 512, by: 512) {
            phrases += try model.accept(samples: Array(samples[offset..<(offset + 512)]))
        }
        return phrases.joined(separator: " ")
    }
}
