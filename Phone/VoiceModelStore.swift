import CryptoKit
import Foundation

/// Use the same pinned manifest for optional pre-bundling and explicit on-device setup.
struct VoiceModelStore: Decodable {
    let revision: String
    let files: [String: String]

    static var bundled: URL? { Bundle.main.url(forResource: "VoiceModels", withExtension: "bundle") }
    static var local: URL { Files.root.appending(path: "VoiceModels", directoryHint: .isDirectory) }
    static var available: Bool { bundled != nil || FileManager.default.fileExists(atPath: local.path) }

    static func manifest() throws -> Self {
        guard let url = Bundle.main.url(forResource: "VoiceModels", withExtension: "json") else {
            throw OwnerRecognition.Failure.model
        }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }

    private func check(_ url: URL, expected: String) throws {
        let digest = SHA256.hash(data: try Data(contentsOf: url, options: .mappedIfSafe))
        guard digest.map({ String(format: "%02x", $0) }).joined() == expected else {
            throw OwnerRecognition.Failure.model
        }
    }

    func verifiedDirectory() throws -> URL {
        let directory = Self.bundled ?? Self.local
        for (name, expected) in files {
            try Task.checkCancellation()
            try check(directory.appending(path: name), expected: expected)
        }
        return directory
    }

    private func fetch(_ url: URL, expected: String, using session: URLSession) async throws -> URL {
        var resume: Data?
        for attempt in 0...2 {
            try Task.checkCancellation()
            do {
                let result: (URL, URLResponse)
                if let resume { result = try await session.download(resumeFrom: resume) }
                else { result = try await session.download(from: url) }
                let (file, response) = result
                do {
                    guard let code = (response as? HTTPURLResponse)?.statusCode,
                          code == 200 || (resume != nil && code == 206) else { throw URLError(.badServerResponse) }
                    try check(file, expected: expected)
                    return file
                } catch {
                    try? FileManager.default.removeItem(at: file)
                    throw error
                }
            } catch {
                guard attempt < 2 else { throw error }
                resume = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data
                try await Task.sleep(for: .seconds(attempt + 1))
            }
        }
        throw OwnerRecognition.Failure.model
    }

    /// The only network operation in this feature. Never include audio, profile or record identifiers.
    func download(progress: @Sendable (Int, Int) async -> Void) async throws {
        let fm = FileManager.default
        let stage = Files.root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: stage) }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let base = "https://huggingface.co/FluidInference/speaker-diarization-coreml/resolve/"
        for (index, name) in files.keys.sorted().enumerated() {
            try Task.checkCancellation()
            guard let remote = URL(string: base + revision + "/" + name), let expected = files[name] else {
                throw OwnerRecognition.Failure.model
            }
            let file = try await fetch(remote, expected: expected, using: session)
            defer { try? fm.removeItem(at: file) }
            let target = stage.appending(path: name)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: file, to: target)
            await progress(index + 1, files.count)
        }
        try Task.checkCancellation()
        try fm.moveItem(at: stage, to: Self.local)
    }
}
