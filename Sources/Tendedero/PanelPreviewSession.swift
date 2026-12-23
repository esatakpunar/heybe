import AppKit

/// A preview walks the panel's list, across kinds, in the order on screen.
/// It keeps its own item, so an edit that drops the item from the search
/// results does not pull the preview away.
@MainActor final class PanelPreviewSession {
    static let pageStep = 10
    let model: QuickPanelModel
    private(set) var currentID: UUID
    private var lastIndex: Int

    init(model: QuickPanelModel, id: UUID) {
        self.model = model; currentID = id; lastIndex = 0
        selectCurrent()
    }
    /// Recordings open in Quick Look and protected items after a prompt, never in this window.
    var ids: [UUID] { model.rows.filter { !$0.isProtected && !($0.kind == .image && $0.fileURL.map(isRecordingFile) == true) }.map(\.id) }
    var record: LibraryRecord? { try? model.store.item(currentID) }
    var kind: LibraryKind? { record?.kind }
    var pinned: Bool { record?.favorite == true }
    var hasCurrentItem: Bool { ids.contains(currentID) }
    /// An edited item can leave the search results and still be shown.
    var isPresentable: Bool { hasCurrentItem || record.map { $0.deletedAt == nil && keptID == $0.id } == true }
    private var keptID: UUID?
    var position: String { let ids = ids; return "\((ids.firstIndex(of: currentID) ?? -1) + 1) / \(ids.count)" }

    @discardableResult func move(_ delta: Int) -> Bool {
        let ids = ids
        guard !ids.isEmpty else { return false }
        // From an item that left the list, a step forward lands on the row that took its place.
        let start = ids.firstIndex(of: currentID) ?? (delta > 0 ? lastIndex - 1 : lastIndex)
        show(ids[max(0, min(ids.count - 1, start + delta))]); return true
    }
    @discardableResult func movePage(_ delta: Int) -> Bool { move(delta * Self.pageStep) }
    @discardableResult func moveToBoundary(last: Bool) -> Bool {
        guard let id = last ? ids.last : ids.first else { return false }
        show(id); return true
    }
    /// Something else changed the item: stay on it while it still exists,
    /// otherwise show the row that took its place.
    func keepOrAdvance() {
        if hasCurrentItem { selectCurrent() }
        else if let record, record.deletedAt == nil, record.onShelf { keptID = currentID }
        else { showNearest(lastIndex) }
    }
    @discardableResult func removeCurrent() -> Bool {
        guard hasCurrentItem else { return false }
        selectCurrent(); let index = lastIndex
        model.removeFromList()
        guard !hasCurrentItem else { return false }
        showNearest(index); return true
    }
    func undoRemoval(then done: @escaping () -> Void) {
        model.undoRemoval()
        model.whenSettled { [weak self] in
            guard let self else { return }
            if let id = self.model.focusedID, self.ids.contains(id) { self.show(id) }
            done()
        }
    }
    func togglePin(then done: @escaping () -> Void) {
        let wasListed = hasCurrentItem
        do { try model.store.toggleFavorite([currentID]) } catch { model.notice = error.localizedDescription }
        // An edited item outside the search results keeps its place on screen.
        if wasListed { reconcile(then: done) } else { keptID = currentID; model.whenSettled(done) }
    }
    func toggleFavorites(then done: @escaping () -> Void) { model.togglePinnedOnly(); reconcile(then: done) }
    @discardableResult func copy() -> Bool { model.copy([currentID]) }
    func saveText(_ text: String) -> Bool {
        do { try model.store.update(currentID) { $0.text = text }; return true }
        catch { model.notice = L("Could not save text history"); return false }
    }

    private func reconcile(then done: @escaping () -> Void) {
        model.whenSettled { [weak self] in
            guard let self else { return }
            if self.hasCurrentItem { self.selectCurrent() } else { self.showNearest(self.lastIndex) }
            done()
        }
    }
    private func showNearest(_ index: Int) {
        let ids = ids
        if !ids.isEmpty { show(ids[max(0, min(index, ids.count - 1))]) }
    }
    private func show(_ id: UUID) { currentID = id; selectCurrent() }
    private func selectCurrent() {
        if let index = ids.firstIndex(of: currentID) { lastIndex = index }
        model.select(currentID); model.loadMoreIfNeeded(currentID)
    }
}
