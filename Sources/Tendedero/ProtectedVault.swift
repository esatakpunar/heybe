import CryptoKit
import Foundation
import LocalAuthentication
import Security

struct ProtectedContent: Codable, Equatable {
    let kind: LibraryKind
    let text: String
}

typealias VaultKeyAgreement = (P256.KeyAgreement.PublicKey) throws -> SharedSecret

/// Where this Mac's private key lives. Tests replace it so they never prompt.
@MainActor protocol VaultKeys {
    var isAvailable: Bool { get }
    func makeKey() throws -> (representation: Data, publicKey: Data)
    func unlock(_ representation: Data, reason: String) async throws -> VaultKeyAgreement
}

/// The key is made in the Secure Enclave and cannot leave it. The chip itself
/// refuses to use it until the user confirms with Touch ID or the Mac password.
@MainActor struct EnclaveVaultKeys: VaultKeys {
    var isAvailable: Bool { SecureEnclave.isAvailable }
    private func access() throws -> SecAccessControl {
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .userPresence], nil) else { throw ProtectedVault.Failure.unavailable }
        return access
    }
    func makeKey() throws -> (representation: Data, publicKey: Data) {
        guard isAvailable else { throw ProtectedVault.Failure.unavailable }
        let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access())
        return (key.dataRepresentation, key.publicKey.x963Representation)
    }
    func unlock(_ representation: Data, reason: String) async throws -> VaultKeyAgreement {
        let context = LAContext()
        do { try await context.evaluateAccessControl(access(), operation: .useKeyKeyExchange, localizedReason: reason) }
        catch let error as LAError where [.userCancel, .appCancel, .systemCancel].contains(error.code) { throw ProtectedVault.Failure.cancelled }
        // A key made by another Mac's chip is refused here or on first use.
        guard let key = try? SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: representation, authenticationContext: context) else { throw ProtectedVault.Failure.foreignKey }
        return { try key.sharedSecretFromKeyAgreement(with: $0) }
    }
}

/// 160 random bits, written so they survive being copied by hand.
enum RecoveryCode {
    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    static func make() -> String {
        var random = SystemRandomNumberGenerator()
        let characters = (0..<32).map { _ in alphabet[Int.random(in: 0..<32, using: &random)] }
        return stride(from: 0, to: 32, by: 4).map { String(characters[$0..<$0 + 4]) }.joined(separator: "-")
    }
    static func normalized(_ value: String) -> String? {
        let characters = value.uppercased().filter { !$0.isWhitespace && $0 != "-" }.map { character -> Character in
            switch character { case "O": "0"; case "I", "L": "1"; default: character }
        }
        return characters.count == 32 && characters.allSatisfy(alphabet.contains) ? String(characters) : nil
    }
    /// The code is already random, so it needs no slow password hashing.
    static func key(_ code: String) throws -> P256.KeyAgreement.PrivateKey {
        guard let code = normalized(code) else { throw ProtectedVault.Failure.wrongCode }
        for attempt in 0..<UInt8.max {
            let bytes = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(code.utf8)), info: Data("heybe.recovery.v1".utf8) + [attempt], outputByteCount: 32)
            if let key = try? P256.KeyAgreement.PrivateKey(rawRepresentation: bytes.withUnsafeBytes { Data($0) }) { return key }
        }
        throw ProtectedVault.Failure.wrongCode
    }
}

/// The encrypted content of protected items, outside the library database.
/// Every item is encrypted twice: to this Mac's chip and to the recovery code.
@MainActor final class ProtectedVault {
    enum Failure: Error, LocalizedError, Equatable {
        case cancelled, unavailable, missing, damaged, foreignKey, wrongCode
        var errorDescription: String? {
            switch self {
            case .cancelled: L("Cancelled")
            case .unavailable: L("This Mac has no security chip for protected items.")
            case .missing: L("The protected content is missing.")
            case .damaged: L("The protected content could not be read. It may be damaged.")
            case .foreignKey: L("This item was protected on another Mac. Use your recovery code in Settings → History.")
            case .wrongCode: L("This recovery code does not match.")
            }
        }
    }
    private struct Entry: Codable { var device: Data; var recovery: Data }
    private struct Contents: Codable {
        var version = 1
        var deviceKey: Data
        var devicePublic: Data
        var recoveryPublic: Data
        var items = [String: Entry]()
    }

    let file: URL
    let keys: any VaultKeys

    init(folder: URL, keys: any VaultKeys) {
        file = folder.appendingPathComponent("Protected", isDirectory: true).appendingPathComponent("vault.json"); self.keys = keys
    }

    var isAvailable: Bool { keys.isAvailable }
    var exists: Bool { FileManager.default.fileExists(atPath: file.path) }

    func create(recoveryCode: String) throws {
        guard !exists else { throw Failure.damaged }
        let key = try keys.makeKey()
        try write(Contents(deviceKey: key.representation, devicePublic: key.publicKey, recoveryPublic: try RecoveryCode.key(recoveryCode).publicKey.x963Representation))
    }
    /// Needs only public keys, so hiding never prompts.
    func seal(_ content: ProtectedContent, id: UUID) throws {
        var contents = try read()
        contents.items[id.uuidString] = try entry(JSONEncoder().encode(content), id: id.uuidString, in: contents)
        try write(contents)
        guard let saved = try read().items[id.uuidString], saved.device == contents.items[id.uuidString]?.device else { throw Failure.damaged }
    }
    func open(_ id: UUID, reason: String) async throws -> ProtectedContent {
        let contents = try read()
        guard let entry = contents.items[id.uuidString] else { throw Failure.missing }
        let agreement = try await keys.unlock(contents.deviceKey, reason: reason)
        return try decode(Self.decrypt(entry.device, publicKey: contents.devicePublic, purpose: Self.purpose("device", id.uuidString), agreement: agreement))
    }
    func remove(_ ids: [UUID]) throws {
        guard exists else { return }
        var contents = try read(); let before = contents.items.count
        for id in ids { contents.items[id.uuidString] = nil }
        if contents.items.count != before { try write(contents) }
    }
    /// For a new or erased Mac: opens every item with the code and encrypts it to this Mac's chip.
    func restore(recoveryCode: String) throws {
        var contents = try read()
        let recovery = try RecoveryCode.key(recoveryCode)
        guard recovery.publicKey.x963Representation == contents.recoveryPublic else { throw Failure.wrongCode }
        let opened = try contents.items.map { id, entry in
            (id, try Self.decrypt(entry.recovery, publicKey: contents.recoveryPublic, purpose: Self.purpose("recovery", id)) { try recovery.sharedSecretFromKeyAgreement(with: $0) })
        }
        let key = try keys.makeKey(); contents.deviceKey = key.representation; contents.devicePublic = key.publicKey
        for (id, data) in opened { contents.items[id] = try entry(data, id: id, in: contents) }
        try write(contents)
    }
    /// `confirm` runs after the user is identified and before anything changes,
    /// so an unsaved new code never replaces a saved one.
    func replaceRecoveryCode(with code: String, reason: String, confirm: () -> Bool = { true }) async throws {
        let recovery = try RecoveryCode.key(code).publicKey.x963Representation
        let agreement = try await keys.unlock(read().deviceKey, reason: reason)
        guard confirm() else { throw Failure.cancelled }
        // Read after the prompt: an item may have been hidden while it was open.
        var contents = try read(); contents.recoveryPublic = recovery
        for (id, old) in contents.items {
            contents.items[id] = try entry(Self.decrypt(old.device, publicKey: contents.devicePublic, purpose: Self.purpose("device", id), agreement: agreement), id: id, in: contents)
        }
        try write(contents)
    }

    // MARK: Encryption

    private func entry(_ data: Data, id: String, in contents: Contents) throws -> Entry {
        Entry(device: try Self.encrypt(data, to: contents.devicePublic, purpose: Self.purpose("device", id)),
              recovery: try Self.encrypt(data, to: contents.recoveryPublic, purpose: Self.purpose("recovery", id)))
    }
    private func decode(_ data: Data) throws -> ProtectedContent {
        guard let content = try? JSONDecoder().decode(ProtectedContent.self, from: data) else { throw Failure.damaged }
        return content
    }
    /// Authenticated with the ciphertext, so an entry opens only as the item it was made for.
    private static func purpose(_ recipient: String, _ id: String) -> Data { Data("heybe.protected.v1|\(recipient)|\(id)".utf8) }
    private static let publicKeyLength = 65
    private static func symmetricKey(_ secret: SharedSecret, once: Data, publicKey: Data, purpose: Data) -> SymmetricKey {
        secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: once + publicKey, sharedInfo: purpose, outputByteCount: 32)
    }
    private static func encrypt(_ data: Data, to publicKey: Data, purpose: Data) throws -> Data {
        let once = P256.KeyAgreement.PrivateKey(), onceKey = once.publicKey.x963Representation
        let secret = try once.sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PublicKey(x963Representation: publicKey))
        guard let box = try AES.GCM.seal(data, using: symmetricKey(secret, once: onceKey, publicKey: publicKey, purpose: purpose), authenticating: purpose).combined else { throw Failure.damaged }
        return onceKey + box
    }
    private static func decrypt(_ data: Data, publicKey: Data, purpose: Data, agreement: VaultKeyAgreement) throws -> Data {
        guard data.count > publicKeyLength, let once = try? P256.KeyAgreement.PublicKey(x963Representation: data.prefix(publicKeyLength)),
              let box = try? AES.GCM.SealedBox(combined: data.dropFirst(publicKeyLength)) else { throw Failure.damaged }
        let secret: SharedSecret
        do { secret = try agreement(once) }
        catch let error as LAError where error.code == .userCancel { throw Failure.cancelled }
        catch { throw Failure.foreignKey }
        do { return try AES.GCM.open(box, using: symmetricKey(secret, once: Data(data.prefix(publicKeyLength)), publicKey: publicKey, purpose: purpose), authenticating: purpose) }
        catch { throw Failure.damaged }
    }

    // MARK: File

    private func read() throws -> Contents {
        guard exists else { throw Failure.missing }
        guard let contents = try? JSONDecoder().decode(Contents.self, from: Data(contentsOf: file)), contents.version == 1 else { throw Failure.damaged }
        return contents
    }
    /// The new file is complete on disk before it takes the old one's place.
    private func write(_ contents: Contents) throws {
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard folder.resolvingSymlinksInPath().path == folder.standardizedFileURL.path else { throw HistoryFiles.Failure.unsafeFile }
        let stage = folder.appendingPathComponent(".write-\(UUID())")
        guard FileManager.default.createFile(atPath: stage.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw HistoryFiles.Failure.unsafeFile }
        do {
            let handle = try FileHandle(forWritingTo: stage)
            try handle.write(contentsOf: JSONEncoder().encode(contents)); try handle.synchronize(); try handle.close()
            guard rename(stage.path, file.path) == 0 else { throw HistoryFiles.Failure.unsafeFile }
        } catch { try? FileManager.default.removeItem(at: stage); throw error }
    }
}
