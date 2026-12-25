import AppKit
import Carbon
import Combine
import os

let log = Logger(subsystem: "app.tendedero.Tendedero", category: "line")

/// One image in the history.
struct Pegged: Identifiable, Equatable {
    let id: UUID
    var url: URL
    var pinned = false
    var managedCopy = false
    var originalPath: String?
    var title: String?
    /// A screen recording rather than a screenshot.
    var isRecording: Bool { isRecordingFile(url) }
}

/// The recent history behind the panel: images here, texts and links beside
/// them. External originals stay in place; private clipboard copies expire.
@MainActor
final class Line: ObservableObject {
    @Published private(set) var items: [Pegged] = []
    @Published var notice: String?
    let texts: TextHistory
    let links: LinkHistory
    let library: LibraryStore?
    let keyboardBindings: KeyboardBindings
    var onFlushPreview: () -> Bool = { true }
    private var librarySubscription: AnyCancellable?
    private let history: ImageHistory
    var historyFiles: HistoryFiles { history.files }
    private let defaults: UserDefaults
    private let copyImageOverride: ((URL) -> Void)?

    var retentionDays: Int { history.retentionDays }
    func retentionDays(for kind: LibraryKind) -> Int { HistoryRetention.days(kind, defaults: defaults) }

    init(defaults: UserDefaults = .standard, inbox: URL = Inbox.folder,
         now: @escaping () -> Date = Date.init,
         moveToTrash: @escaping (URL) throws -> URL = HistoryFiles.systemTrash,
         copyImage: ((URL) -> Void)? = nil, library: LibraryStore? = nil, pruneOnLoad: Bool = true) {
        self.library = library
        self.defaults = defaults
        keyboardBindings = KeyboardBindings(defaults: defaults)
        copyImageOverride = copyImage
        texts = TextHistory(defaults: defaults, folder: inbox.appendingPathComponent("Texts"), now: now, moveToTrash: moveToTrash, library: library, pruneOnLoad: pruneOnLoad)
        links = LinkHistory(store: library)
        history = ImageHistory(defaults: defaults, inbox: inbox, now: now, moveToTrash: moveToTrash, pruneOnLoad: pruneOnLoad, library: library)
        items = history.entries.map(pegged)
        if let library { librarySubscription = library.$revision.dropFirst().sink { [weak self, weak library] _ in if library?.changedKinds.contains(.image) == true { self?.syncHistory() } } }
    }

    func setRetentionDays(_ days: Int) {
        history.setRetentionDays(days)
        texts.prune()
        syncHistory()
    }
    func setRetentionDays(_ days: Int, for kind: LibraryKind) {
        guard ImageHistory.dayChoices.contains(days) else { return }
        if kind == .image {
            for other in [LibraryKind.text, .link] where defaults.object(forKey: HistoryRetention.key(other)) == nil {
                defaults.set(retentionDays(for: other), forKey: HistoryRetention.key(other))
            }
            setRetentionDays(days); return
        }
        objectWillChange.send(); defaults.set(days, forKey: HistoryRetention.key(kind))
        if let library { do { try library.prune() } catch { notice = error.localizedDescription } }
        else { texts.prune() }
    }

    var newestID: UUID? { items.first?.id }
    var liveCount: Int { items.count }

    var copyLatestShortcut: KeyShortcut? {
        guard let data = defaults.data(forKey: "copyLatestShortcut"),
              let value = try? JSONDecoder().decode(KeyShortcut.self, from: data), value.isValid else { return nil }
        return value
    }

    func saveCopyLatestShortcut(_ value: KeyShortcut?) {
        if let value, value.isValid, let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: "copyLatestShortcut")
        } else if value == nil { defaults.removeObject(forKey: "copyLatestShortcut") }
    }
    var libraryShortcut: KeyShortcut? {
        guard let data = defaults.data(forKey: "libraryShortcut"), let value = try? JSONDecoder().decode(KeyShortcut.self, from: data), value.isValid else { return nil }; return value
    }
    func saveLibraryShortcut(_ value: KeyShortcut?) {
        if let value, value.isValid, let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: "libraryShortcut") }
        else if value == nil { defaults.removeObject(forKey: "libraryShortcut") }
    }

    /// The standard one unless changed; an empty value means none.
    func captureShortcut(_ kind: CaptureShortcut) -> KeyShortcut? {
        guard let data = defaults.data(forKey: kind.rawValue) else { return kind.standard }
        guard let value = try? JSONDecoder().decode(KeyShortcut.self, from: data), value.isValid else { return nil }; return value
    }
    func saveCaptureShortcut(_ value: KeyShortcut?, for kind: CaptureShortcut) {
        defaults.set(value.flatMap { try? JSONEncoder().encode($0) } ?? Data(), forKey: kind.rawValue)
    }

    // MARK: Capture and removal

    @discardableResult
    func hang(_ url: URL) -> UUID? {
        guard !items.contains(where: { $0.url == url }), decodeThumbnail(url, maxPixels: 320) != nil else { return nil }
        if let library {
            do { return try library.captureImage(url).id }
            catch { notice = L("Library could not be saved or opened"); return nil }
        }
        history.add(url); syncHistory()
        return items.first { $0.url == url }?.id
    }

    func drop(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        if let library { do { try library.removeFromShelf([id]) } catch { notice = error.localizedDescription }; return }
        history.remove(item.url)
        items.removeAll { $0.id == id }
    }

    /// Images whose file was deleted or moved away leave by themselves.
    func prune() {
        history.prune()
        texts.prune()
        syncHistory()
    }

    // MARK: Actions on one image

    @discardableResult func copy(_ id: UUID) -> Bool {
        copyItems(items.filter { $0.id == id })
    }

    @discardableResult func copyItems(_ images: [Pegged], to pasteboard: NSPasteboard? = nil) -> Bool {
        guard onFlushPreview() else { return false }
        let images = library == nil ? images : images.compactMap { snapshot in items.first { $0.id == snapshot.id } }
        guard !images.isEmpty else { return false }
        if let copyImageOverride, pasteboard == nil { images.forEach { copyImageOverride($0.url) } }
        else {
            do {
                guard ClipboardTransfer.write(try ClipboardTransfer.imageItems(images.map(\.url)), to: pasteboard ?? .general) else {
                    notice = L("Could not copy selected items"); return false
                }
            } catch { notice = L("Could not copy selected items"); return false }
        }
        try? library?.markCopied(images.map(\.id))
        return true
    }

    @discardableResult
    func togglePin(_ id: UUID) throws -> Bool {
        guard onFlushPreview() else { throw HistoryFiles.Failure.unsafeFile }
        guard let index = items.firstIndex(where: { $0.id == id }),
              let entry = try history.togglePin(items[index].url, id: id) else { return false }
        items[index].url = entry.url
        items[index].pinned = entry.pinned
        items[index].originalPath = entry.originalPath
        items[index].managedCopy = history.files.isAppCopy(entry.url)
        return entry.pinned
    }

    /// Moves an app copy to the Trash and takes the image off the list.
    func trash(_ id: UUID) {
        guard onFlushPreview() else { return }
        guard let item = items.first(where: { $0.id == id }) else { return }
        if let library { do { try library.trash([id]) } catch { notice = error.localizedDescription }; return }
        if history.files.isAppCopy(item.url) {
            do { try history.files.trashAppCopy(item.url) }
            catch { notice = L("Some app copies could not be moved to Trash"); return }
        }
        drop(id)
    }

    /// Whether the file lives in the app's own folder. Files anywhere else,
    /// like the Desktop, stay where they are.
    func isInInbox(_ id: UUID) -> Bool {
        guard let item = items.first(where: { $0.id == id }) else { return false }
        return history.files.isAppCopy(item.url)
    }

    /// Inbox mode: keep a screenshot by moving it to the Desktop.
    func saveToDesktop(_ id: UUID, desktop: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")) {
        guard onFlushPreview() else { return }
        guard let item = items.first(where: { $0.id == id }) else { return }
        let target = uniqueURL(in: desktop, for: item.url.lastPathComponent)
        do {
            // With the Library the record keeps pointing at the app's file, so it is copied, not moved.
            if library != nil { try FileManager.default.copyItem(at: item.url, to: target) }
            else { try FileManager.default.moveItem(at: item.url, to: target) }
            drop(id)
        } catch {
            log.error("Could not save to Desktop: \(error.localizedDescription, privacy: .public)")
            NSSound.beep()
        }
    }

    private func uniqueURL(in folder: URL, for name: String) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(n)").appendingPathExtension(ext)
            n += 1
        }
        return candidate
    }

    /// Quick Look on this image, with the other images a key press away.
    func quickLook(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        QuickLook.shared.show(items.map(\.url), at: index)
    }

    // MARK: Persistence

    private func pegged(_ entry: ImageHistory.Entry) -> Pegged {
        Pegged(id: entry.id, url: entry.url, pinned: entry.pinned, managedCopy: history.files.isAppCopy(entry.url),
               originalPath: entry.originalPath, title: entry.title)
    }
    private func syncHistory() {
        let updated = history.entries.map(pegged)
        if updated != items { items = updated }
    }
}
