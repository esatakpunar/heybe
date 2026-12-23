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
    /// Changes on another Mac and when this one is erased.
    var macIdentity: Data { get }
    func makeKey() throws -> (representation: Data, publicKey: Data)
    func unlock(_ representation: Data, reason: String) async throws -> VaultKeyAgreement
}

/// The key is made in the Secure Enclave and cannot leave it. The chip itself
/// refuses to use it until the user confirms with Touch ID or the Mac password.
@MainActor struct EnclaveVaultKeys: VaultKeys {
    var isAvailable: Bool { SecureEnclave.isAvailable }
    var macIdentity: Data {
        var hardware = [UInt8](repeating: 0, count: 16), wait = timespec(tv_sec: 1, tv_nsec: 0)
        guard gethostuuid(&hardware, &wait) == 0 else { return Data() }
        let volume = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
        return Data(hardware) + Data((volume ?? "").utf8)
    }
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
        // The vault has already checked that this Mac made this exact key.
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
        case cancelled, unavailable, missing, damaged, foreignKey, wrongCode, busy
        var errorDescription: String? {
            switch self {
            case .cancelled: L("Cancelled")
            case .unavailable: L("This Mac has no security chip for protected items.")
            case .missing: L("The protected content is missing.")
            case .damaged: L("The protected content could not be read. It may be damaged.")
            case .foreignKey: L("This Mac does not have the key for its protected items. Enter your recovery code in Settings → History.")
            case .busy: L("Another copy of Heybe is using the protected items. Try again.")
            case .wrongCode: L("This recovery code does not match.")
            }
        }
    }
    private struct Entry: Codable, Equatable { var device: Data; var recovery: Data }
    private struct Contents: Codable, Equatable {
        var version = 1
        var deviceKey: Data
        var devicePublic: Data
        /// Ties the key to this Mac and shows any change to it.
        var binding = Data()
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

    /// Also true when the vault came from another Mac but holds nothing.
    var needsSetup: Bool {
        guard exists else { return true }
        guard let contents = try? read() else { return false }
        return contents.items.isEmpty && !isOwnKey(contents)
    }
    func create(recoveryCode: String) throws {
        try withLock {
            guard needsSetup else { throw Failure.damaged }
            let key = try keys.makeKey()
            var contents = Contents(deviceKey: key.representation, devicePublic: key.publicKey, recoveryPublic: try RecoveryCode.key(recoveryCode).publicKey.x963Representation)
            contents.binding = binding(contents)
            try write(contents)
        }
    }
    /// Needs only public keys, so hiding never prompts.
    func seal(_ content: ProtectedContent, id: UUID) throws {
        try withLock {
            var contents = try read(); try requireOwnKey(contents)
            let sealed = try entry(JSONEncoder().encode(content), id: id.uuidString, in: contents)
            contents.items[id.uuidString] = sealed
            try write(contents)
            guard try read().items[id.uuidString] == sealed else { throw Failure.damaged }
        }
    }
    func open(_ id: UUID, reason: String) async throws -> ProtectedContent {
        let contents = try read()
        guard let entry = contents.items[id.uuidString] else { throw Failure.missing }
        try requireOwnKey(contents)
        let agreement = try await keys.unlock(contents.deviceKey, reason: reason)
        return try decode(Self.decrypt(entry.device, publicKey: contents.devicePublic, purpose: Self.purpose("device", id.uuidString), agreement: agreement))
    }
    func remove(_ ids: [UUID]) throws {
        guard exists else { return }
        try withLock {
            var contents = try read(); let before = contents.items.count
            for id in ids { contents.items[id.uuidString] = nil }
            if contents.items.count != before { try write(contents) }
        }
    }
    /// For a new or erased Mac: opens every item with the code and encrypts it
    /// to this Mac's chip. Returns how many items are damaged; those stay as
    /// they are, and never cost the user the others.
    @discardableResult func restore(recoveryCode: String) throws -> Int {
        try withLock {
            var contents = try read()
            let recovery = try RecoveryCode.key(recoveryCode)
            guard recovery.publicKey.x963Representation == contents.recoveryPublic else { throw Failure.wrongCode }
            let opened = contents.items.compactMap { id, entry -> (String, Data)? in
                (try? Self.decrypt(entry.recovery, publicKey: contents.recoveryPublic, purpose: Self.purpose("recovery", id)) { try recovery.sharedSecretFromKeyAgreement(with: $0) }).map { (id, $0) }
            }
            let damaged = contents.items.count - opened.count
            // This Mac's own key may still open what the code cannot.
            guard damaged == 0 || !isOwnKey(contents) && !opened.isEmpty else { throw Failure.damaged }
            let key = try keys.makeKey(); contents.deviceKey = key.representation; contents.devicePublic = key.publicKey
            contents.binding = binding(contents)
            for (id, data) in opened { contents.items[id] = try entry(data, id: id, in: contents) }
            try write(contents)
            return damaged
        }
    }
    /// `confirm` shows the new code. It runs only after every item is known to
    /// work with it, and nothing is written until the user has saved it.
    func replaceRecoveryCode(with code: String, reason: String, confirm: () -> Bool = { true }) async throws {
        let recovery = try RecoveryCode.key(code).publicKey.x963Representation
        let first = try read(); try requireOwnKey(first)
        let agreement = try await keys.unlock(first.deviceKey, reason: reason)
        func converted(_ old: Contents) throws -> Contents {
            guard old.deviceKey == first.deviceKey else { throw Failure.busy }
            var contents = old; contents.recoveryPublic = recovery
            for (id, value) in old.items {
                contents.items[id] = try entry(Self.decrypt(value.device, publicKey: old.devicePublic, purpose: Self.purpose("device", id), agreement: agreement), id: id, in: contents)
            }
            return contents
        }
        let before = try read(), ready = try converted(before)
        guard confirm() else { throw Failure.cancelled }
        try withLock {
            // An item may have been hidden while the code was on screen.
            let current = try read()
            try write(current == before ? ready : converted(current))
        }
    }

    // MARK: This Mac's key

    /// A damaged key can stop the whole Mac inside its security chip instead of
    /// being refused. The chip therefore only ever receives a key that is byte
    /// for byte what this Mac made; anything else needs the recovery code.
    private func binding(_ contents: Contents) -> Data {
        var hash = SHA256()
        for part in [Data("heybe.binding.v1".utf8), keys.macIdentity, contents.deviceKey, contents.devicePublic] {
            withUnsafeBytes(of: UInt64(part.count).littleEndian) { hash.update(bufferPointer: $0) }
            hash.update(data: part)
        }
        return Data(hash.finalize())
    }
    private func isOwnKey(_ contents: Contents) -> Bool { contents.binding == binding(contents) }
    private func requireOwnKey(_ contents: Contents) throws { guard isOwnKey(contents) else { throw Failure.foreignKey } }

    // MARK: Lock

    private var lockDepth = 0
    /// Two copies of the app can share the library. Without this, one could
    /// write its older vault over an item the other has just hidden.
    func withLock<T>(_ body: () throws -> T) throws -> T {
        if lockDepth == 0 {
            try makeFolder()
            let descriptor = Darwin.open(file.deletingLastPathComponent().appendingPathComponent(".lock").path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard descriptor >= 0 else { throw HistoryFiles.Failure.unsafeFile }
            defer { close(descriptor) }
            var attempts = 0
            while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
                attempts += 1
                guard attempts < 50 else { throw Failure.busy }
                usleep(20_000)
            }
            lockDepth += 1; defer { lockDepth -= 1 }
            return try body()
        }
        return try body()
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
    @discardableResult private func makeFolder() throws -> URL {
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard folder.resolvingSymlinksInPath().path == folder.standardizedFileURL.path else { throw HistoryFiles.Failure.unsafeFile }
        return folder
    }
    /// The new file is complete on disk before it takes the old one's place.
    private func write(_ contents: Contents) throws {
        let folder = try makeFolder()
        let stage = folder.appendingPathComponent(".write-\(UUID())")
        guard FileManager.default.createFile(atPath: stage.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw HistoryFiles.Failure.unsafeFile }
        do {
            let handle = try FileHandle(forWritingTo: stage)
            try handle.write(contentsOf: JSONEncoder().encode(contents)); try handle.synchronize(); try handle.close()
            guard rename(stage.path, file.path) == 0 else { throw HistoryFiles.Failure.unsafeFile }
        } catch { try? FileManager.default.removeItem(at: stage); throw error }
    }
}
