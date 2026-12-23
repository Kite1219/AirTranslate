import Foundation

/// These are optional and independent of the v1 pack. Only explicit Settings
/// actions create a URLSession. No fetches on Start or during interpretation.
enum ExtraAsset: String {
    case voices = "Regional-v1.onnx"
    case speaker = "Speaker-v1.onnx"

    var url: URL {
        switch self {
        case .voices:
            return URL(string: "https://huggingface.co/CakeByVPBank/piper-pgl-v4-vi_VN-version39_epoch39/resolve/8ea50134bea762f6a1faac671e1a33c41871289c/vi_VN-csa-voice-piper-v3-medium.onnx")!
        case .speaker:
            return URL(string: "https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-recongition-models/wespeaker_en_voxceleb_resnet34_LM.onnx")!
        }
    }

    var bytes: Int { self == .voices ? 77_100_991 : 26_530_589 }
    var location: URL { URL.applicationSupportDirectory.appending(path: rawValue) }
    var installed: Bool { FileManager.default.fileExists(atPath: location.path) }
    private var digest: String {
        self == .voices ? "99424831c88afec929eba3aef83a1b3d92f261b0bdc771bc2458f7f1ba63b6d2"
                        : "ce2c5db3fb2c438f1d58de35577c951bc27ea0d41ef74968de4a480a1a59e39b"
    }

    func verify(_ file: URL? = nil) throws {
        let regional = self == .voices
        try ModelPack.verifyFile(file ?? location, bytes: bytes + (regional ? 131 : 0),
            digest: regional ? "9f9a5e43541c9504bb15eda2c74986618cb19885a661e6cb306de4b3e9da21c2" : digest)
    }

    func install(progress: @escaping @Sendable (Int) -> Void) async throws {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.allowsCellularAccess = false
        cfg.allowsExpensiveNetworkAccess = false
        cfg.timeoutIntervalForResource = 900
        let session = URLSession(configuration: cfg)
        defer { session.invalidateAndCancel() }
        let (temp, response) = try await session.download(for: URLRequest(url: url), delegate: DownloadProgress(report: progress))
        let fm = FileManager.default
        defer { try? fm.removeItem(at: temp) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw StreamFailure.models }
        try ModelPack.verifyFile(temp, bytes: bytes, digest: digest)
        if self == .voices {
            // Piper stores these in its JSON sidecar. Sherpa reads ONNX
            // ModelProto.metadata_props (field 14). Append only metadata to
            // the verified original. No change to any tensor or operator.
            let file = try FileHandle(forWritingTo: temp)
            defer { try? file.close() }
            try file.seekToEnd()
            for (key, value) in [("model_type","vits"),("comment","piper"),("language","Vietnamese"),
                                 ("voice","vi"),("has_espeak","1"),("n_speakers","5"),("sample_rate","22050")] {
                var pair = Data([10, UInt8(key.utf8.count)])
                pair.append(contentsOf: key.utf8)
                pair.append(contentsOf: [18, UInt8(value.utf8.count)])
                pair.append(contentsOf: value.utf8)
                try file.write(contentsOf: Data([114, UInt8(pair.count)]) + pair)
            }
        }
        try verify(temp)
        try Task.checkCancellation()
        try fm.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
        try fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                             ofItemAtPath: temp.path)
        var staged = temp
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try staged.setResourceValues(values)
        if installed { _ = try fm.replaceItemAt(location, withItemAt: temp) }
        else { try fm.moveItem(at: temp, to: location) }
    }
}
