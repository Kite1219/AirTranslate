import Foundation
import CryptoKit

struct ModelPack: Decodable {
    struct Asset: Decodable {
        let name: String
        let member: String
        let bytes: Int
        let sha256: String
    }

    let path: String
    let bytes: Int
    let sha256: String
    let files: [Asset]

    static let folder = URL.applicationSupportDirectory.appending(path: "Speech-v1", directoryHint: .isDirectory)
    static let accuracyFolder = URL.applicationSupportDirectory.appending(path: "English-v2", directoryHint: .isDirectory)
    static let manifest = load("OfflineAssets")
    static let accurate = load("EnglishAssets")
    private static func load(_ name: String) -> [ModelPack] {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json"),
              let bytes = try? Data(contentsOf: url),
              let packs = try? JSONDecoder().decode([ModelPack].self, from: bytes)
        else { return [] }
        return packs
    }
    static var downloadSize: Int { manifest.reduce(0) { $0 + $1.bytes } }
    static var accuracySize: Int { accurate.reduce(0) { $0 + $1.bytes } }
    static var accuracyInstalled: Bool { FileManager.default.fileExists(atPath: accuracyFolder.path) }
    static var installed: Bool { FileManager.default.fileExists(atPath: folder.path) }

    static func verify(in directory: URL = folder, packs: [ModelPack] = manifest) async throws {
        guard !packs.isEmpty else { throw StreamFailure.models }
        for file in packs.flatMap(\.files) {
            try verifyFile(directory.appending(path: file.name), bytes: file.bytes, digest: file.sha256)
        }
    }

    static func install(accuracy: Bool = false, progress: @escaping @Sendable (Int) -> Void) async throws {
        let folder = accuracy ? accuracyFolder : Self.folder
        let packs = accuracy ? accurate : manifest
        let fm = FileManager.default
        let staging = folder.deletingLastPathComponent().appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true,
                               attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        defer { try? fm.removeItem(at: staging) }
        let config = URLSessionConfiguration.ephemeral
        config.allowsCellularAccess = false
        config.allowsExpensiveNetworkAccess = false
        config.timeoutIntervalForResource = 1200
        let network = URLSession(configuration: config)
        defer { network.invalidateAndCancel() }
        var completed = 0
        for pack in packs {
            try Task.checkCancellation()
            let url = URL(string: "https://github.com/k2-fsa/sherpa-onnx/releases/download/" + pack.path)!
            let monitor = DownloadProgress { [completed] written in
                progress(completed + min(written, pack.bytes))
            }
            let (local, response) = try await network.download(for: URLRequest(url: url), delegate: monitor)
            defer { try? fm.removeItem(at: local) }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw StreamFailure.models }
            try pack.unpack(local, into: staging)
            completed += pack.bytes
            progress(completed)
        }
        try await verify(in: staging, packs: packs)
        try Task.checkCancellation()
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var stagedDirectory = staging
        try stagedDirectory.setResourceValues(values)
        if fm.fileExists(atPath: folder.path) {
            _ = try fm.replaceItemAt(folder, withItemAt: staging)
        } else {
            try fm.moveItem(at: staging, to: folder)
        }
    }

    static func verifyFile(_ url: URL, bytes: Int, digest: String) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard try handle.seekToEnd() == UInt64(bytes) else { throw StreamFailure.models }
        try handle.seek(toOffset: 0)
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 512 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        let actual = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard actual == digest else { throw StreamFailure.models }
    }

    /// The archive is authenticated before parsing. Only regular files from the
    /// bundled allowlist are written, always under app-chosen flat filenames.
    func unpack(_ archive: URL, into directory: URL) throws {
        try Self.verifyFile(archive, bytes: bytes, digest: sha256)
        if let file = files.first, files.count == 1, file.member.isEmpty {
            try FileManager.default.copyItem(at: archive, to: directory.appending(path: file.name))
            return
        }
        guard let stream = BZ2_bzopen(archive.path, "rb") else { throw StreamFailure.models }
        defer { BZ2_bzclose(stream) }
        var buffer = [UInt8](repeating: 0, count: 65536)
        func read(_ count: Int) throws {
            try Task.checkCancellation()
            let n = buffer.withUnsafeMutableBytes { BZ2_bzread(stream, $0.baseAddress, Int32(count)) }
            guard Int(n) == count else { throw StreamFailure.models }
        }
        var missing = files
        while !missing.isEmpty {
            try read(512)
            let name = String(decoding: buffer.prefix(100).prefix { $0 != 0 }, as: UTF8.self)
            let octal = String(decoding: buffer[124..<136].prefix { $0 != 0 }, as: UTF8.self)
            guard !name.isEmpty, var size = Int(octal.trimmingCharacters(in: .whitespaces), radix: 8),
                  size >= 0 else { throw StreamFailure.models }
            let padding = (512 - size % 512) % 512
            var output: FileHandle?
            if [0, 48].contains(buffer[156]),
               let index = missing.firstIndex(where: { name.split(separator: "/").last == Substring($0.member) }) {
                let file = missing.remove(at: index)
                guard size == file.bytes else { throw StreamFailure.models }
                let url = directory.appending(path: file.name)
                guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw StreamFailure.models }
                output = try FileHandle(forWritingTo: url)
            }
            while size > 0 {
                let count = min(size, buffer.count)
                try read(count)
                if let output { try output.write(contentsOf: Data(buffer.prefix(count))) }
                size -= count
            }
            try output?.close()
            if padding > 0 { try read(padding) }
        }
    }
}

final class DownloadProgress: NSObject, URLSessionDownloadDelegate {
    let report: @Sendable (Int) -> Void
    init(report: @escaping @Sendable (Int) -> Void) { self.report = report }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {}
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytes: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite expected: Int64) {
        report(Int(totalBytesWritten))
    }
}
