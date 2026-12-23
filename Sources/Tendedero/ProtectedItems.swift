import AppKit

/// Moves an item between the readable library and the vault. The library keeps
/// only the name; the content exists in the vault alone.
@MainActor final class ProtectedItems {
    let vault: ProtectedVault
    private let store: LibraryStore

    init(store: LibraryStore, keys: (any VaultKeys)? = nil) {
        self.store = store; vault = ProtectedVault(folder: store.root, keys: keys ?? EnclaveVaultKeys())
        store.onErased = { [vault] ids in try? vault.remove(ids) }
    }
    func isProtected(_ id: UUID) -> Bool { (try? store.item(id))?.isProtected == true }

    /// The encrypted copy is on disk and read back before the original goes.
    func hide(_ id: UUID, name: String) throws {
        let name = try LibraryStore.validItemName(name)
        guard let record = try store.item(id), record.deletedAt == nil, !record.isProtected, let content = record.protectableContent else { throw HistoryFiles.Failure.unsafeFile }
        try vault.withLock {
            try vault.seal(content, id: id)
            try store.replaceWithProtected(id, expecting: content, name: name)
        }
    }
    func open(_ id: UUID) async throws -> ProtectedContent {
        try await vault.open(id, reason: L("open a protected item"))
    }
    func stopHiding(_ id: UUID) async throws {
        let content = try await open(id)
        try vault.withLock {
            try store.replaceProtected(id, with: content)
            // The item is readable already; a leftover here is only ciphertext.
            try? vault.remove([id])
        }
    }
}

extension LibraryRecord {
    var isProtected: Bool { protected == true }
    var hasNoContent: Bool { text == nil && originalURL == nil && normalizedURL == nil && metadataTitle == nil && author == nil && thumbnailPath == nil && path == nil }
    var protectableContent: ProtectedContent? {
        switch kind {
        case .text: text.flatMap { $0.isEmpty ? nil : ProtectedContent(kind: .text, text: $0) }
        case .link: originalURL.map { ProtectedContent(kind: .link, text: $0) }
        case .image: nil
        }
    }
}

/// Protected content on the clipboard: marked so clipboard apps skip it, and
/// cleared after a short time unless something newer was copied.
@MainActor final class ProtectedClipboard {
    static let lifetime: TimeInterval = 30
    private static let marker = NSPasteboard.PasteboardType("io.github.esatakpunar.heybe.protected")
    private var pending: (board: NSPasteboard, count: Int)?
    private var timer: Timer?

    static func items(_ content: ProtectedContent) -> [NSPasteboardItem] {
        let item = NSPasteboardItem()
        item.setString(content.text, forType: .string)
        for type in [marker, .init("org.nspasteboard.ConcealedType"), .init("org.nspasteboard.TransientType")] { item.setData(Data(), forType: type) }
        return [item]
    }
    func clearLater(_ board: NSPasteboard) {
        guard board.types?.contains(Self.marker) == true else { return }
        pending = (board, board.changeCount)
        timer?.invalidate()
        let timer = Timer(timeInterval: Self.lifetime, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.clearNow() } }
        RunLoop.main.add(timer, forMode: .common); self.timer = timer
    }
    func clearNow() {
        timer?.invalidate(); timer = nil
        guard let pending else { return }
        self.pending = nil
        if pending.board.changeCount == pending.count { pending.board.clearContents() }
    }
}
