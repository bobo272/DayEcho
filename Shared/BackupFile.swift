#if !os(watchOS)
import CommonCrypto
import CryptoKit
import Foundation
import Security

/// Format: magic + version, 16-byte salt, CryptoKit's combined nonce, ciphertext and tag.
/// The format and work factor are fixed by the version, never selected by the input file.
enum BackupFile {
    typealias Failure = TextBackup.Failure
    private static let header = Data("DayEcho".utf8) + [1]
    // v2 has the same envelope. An older reader must reject a backup whose exclusions it cannot honor.
    private static let scopedHeader = Data("DayEcho".utf8) + [2]
    private static func supported(_ data: Data) -> Bool {
        data.starts(with: header) || data.starts(with: scopedHeader)
    }
    private static let saltLength = 16
    static let byteLimit = 32_000_000

    static func validPassword(_ password: String) -> Bool {
        password.trimmingCharacters(in: .whitespacesAndNewlines).count >= 10
    }

    private static func key(_ password: String, salt: Data) throws -> SymmetricKey {
        guard validPassword(password) else { throw Failure.password }
        var utf8 = password.precomposedStringWithCanonicalMapping.utf8CString
        var derived = Data(count: 32)
        defer {
            derived.resetBytes(in: 0..<32)
            _ = utf8.withUnsafeMutableBytes { $0.initializeMemory(as: UInt8.self, repeating: 0) }
        }
        let status = utf8.withUnsafeBufferPointer { pass in
            salt.withUnsafeBytes { random in
                derived.withUnsafeMutableBytes { output in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pass.baseAddress, pass.count - 1,
                                          random.bindMemory(to: UInt8.self).baseAddress, random.count,
                                          CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000,
                                          output.bindMemory(to: UInt8.self).baseAddress, output.count)
                }
            }
        }
        guard status == kCCSuccess else { throw Failure.unreadable }
        return SymmetricKey(data: derived)
    }

    static func seal(_ backup: TextBackup, password: String) throws -> Data {
        try Task.checkCancellation()
        let plaintext = try JSONEncoder().encode(backup)
        guard plaintext.count + header.count + saltLength + 28 <= byteLimit else { throw Failure.tooLarge }
        var salt = Data(count: saltLength)
        let result = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!) }
        guard result == errSecSuccess else { throw Failure.unreadable }
        let version = backup.records.contains { $0.excludedFromSummary == true } ? scopedHeader : header
        let prefix = version + salt
        let secret = try key(password, salt: salt)
        try Task.checkCancellation()
        let box = try AES.GCM.seal(plaintext, using: secret, authenticating: prefix)
        guard let combined = box.combined else { throw Failure.unreadable }
        return prefix + combined
    }

    static func open(_ data: Data, password: String) throws -> TextBackup {
        try Task.checkCancellation()
        guard data.count <= byteLimit else { throw Failure.tooLarge }
        let offset = header.count + saltLength
        guard data.count > offset + 28, supported(data) else { throw Failure.invalid }
        let prefix = data.prefix(offset)
        let secret = try key(password, salt: prefix.suffix(saltLength))
        try Task.checkCancellation()
        guard let box = try? AES.GCM.SealedBox(combined: data.dropFirst(offset)),
              let plaintext = try? AES.GCM.open(box, using: secret, authenticating: prefix)
        else { throw Failure.unreadable }
        guard let backup = try? JSONDecoder().decode(TextBackup.self, from: plaintext) else { throw Failure.invalid }
        try backup.validate()
        return backup
    }

    static func read(_ file: URL) throws -> Data {
        guard file.isFileURL else { throw Failure.invalid }
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        var current = file
        current.removeAllCachedResourceValues()
        let info = try current.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize,
              size > 0 else { throw Failure.invalid }
        guard size <= byteLimit else { throw Failure.tooLarge }
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        guard let data = try input.read(upToCount: size + 1), data.count == size, supported(data)
        else { throw Failure.invalid }
        return data
    }
}
#endif
