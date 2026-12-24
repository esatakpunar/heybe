import AppKit
import Combine

/// The quick panel's single list: every live clipboard item, newest first,
/// narrowed by one query, one kind and an optional pinned-only filter.
@MainActor final class QuickPanelModel: ObservableObject {
    static let pageSize = 200
    static let kinds: [LibraryKind?] = [nil, .image, .text, .link]

    @Published private(set) var rows = [LibraryRecord]()
    @Published private(set) var query = ""
    @Published private(set) var kind: LibraryKind?
    @Published private(set) var pinnedOnly = false
    @Published private(set) var selectedIDs = Set<UUID>()
    @Published private(set) var focusedID: UUID?
    @Published private(set) var isLoading = false
    @Published var notice: String?
    /// The key for something just done without it.
    @Published var tip: TaughtShortcut?
    /// The list of shortcuts stands in for the history.
    @Published var showsShortcuts = false
    /// The row the number keys count from, while the keys are shown.
    @Published private(set) var firstSlot: Int?
    var onVisibleLinks: (([UUID]) -> Void)?
    /// The index of the top row on screen, asked from the view at the moment a
    /// numbered key needs it: rows can move without the list scrolling.
    var firstVisibleIndex: () -> Int = { 0 }
    /// Changes whenever the list has to show its first row again.
    @Published private(set) var returnsToTop = 0

    let store: LibraryStore
    let pasteboard: NSPasteboard
    let coach: ShortcutCoach
    private let debounce: TimeInterval
    private var limit = QuickPanelModel.pageSize
    private var hasMore = false
    private var generation = 0
    private var scheduled: DispatchWorkItem?
    /// A new query, filter or opening starts at the top. The wish survives a
    /// background refresh that overtakes the load it was made for.
    private var selectsFirst = true
    private var anchorID: UUID?
    /// Steps a held arrow key asked for beyond the loaded rows.
    private var owed: (delta: Int, extending: Bool)?
    private var waiting = [() -> Void]()
    private var restarts = 0
    private var subscriptions = Set<AnyCancellable>()

    init(store: LibraryStore, pasteboard: NSPasteboard = .general, debounce: TimeInterval = 0.08) {
        coach = ShortcutCoach(defaults: store.defaults)
        self.store = store; self.pasteboard = pasteboard; self.debounce = max(0, debounce)
        store.$revision.dropFirst().sink { [weak self] _ in self?.load() }.store(in: &subscriptions)
        store.$searchRevision.dropFirst().sink { [weak self] _ in
            guard let self, !self.trimmedQuery.isEmpty else { return }
            self.load()
        }.store(in: &subscriptions)
    }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    var actionIDs: [UUID] { rows.lazy.map(\.id).filter(selectedIDs.contains) }
    /// The one selected row, when Heybe has an editor for it.
    var editableRow: LibraryRecord? {
        guard selectedIDs.count == 1, let row = rows.first(where: { selectedIDs.contains($0.id) }) else { return nil }
        switch row.kind {
        case .text: return row.isProtected ? nil : row
        case .image: return row.fileURL.map(isRecordingFile) == false ? row : nil
        case .link: return nil
        }
    }
    func index(of id: UUID?) -> Int? { id.flatMap { id in rows.firstIndex { $0.id == id } } }

    // MARK: Filters

    /// Every opening starts from the whole history with the newest item selected.
    func reset() {
        waiting.removeAll()
        query = ""; kind = nil; pinnedOnly = false; notice = nil; tip = nil; showsShortcuts = false
        restart()
    }
    func setQuery(_ value: String) {
        guard value != query else { return }
        query = value; showsShortcuts = false; restart(after: debounce)
    }
    func setKind(_ value: LibraryKind?) {
        guard value != kind else { return }
        kind = value; restart()
    }
    func cycleKind(_ delta: Int) {
        let count = Self.kinds.count, current = Self.kinds.firstIndex(of: kind) ?? 0
        setKind(Self.kinds[((current + delta) % count + count) % count])
    }
    func togglePinnedOnly() { pinnedOnly.toggle(); restart() }

    private func restart(after delay: TimeInterval = 0) {
        limit = Self.pageSize; selectsFirst = true; owed = nil; restarts += 1
        load(after: delay)
    }

    // MARK: Loading

    /// Runs once the rows match the query on screen, so Return right after
    /// typing never acts on a result of the previous query.
    func whenSettled(_ action: @escaping () -> Void) {
        if isLoading { waiting.append(action) } else { action() }
    }

    private func load(after delay: TimeInterval = 0) {
        generation += 1; isLoading = true
        scheduled?.cancel(); scheduled = nil
        guard delay > 0 else { fetch(); return }
        let work = DispatchWorkItem { [weak self] in self?.fetch() }
        scheduled = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func fetch() {
        let generation = generation, limit = limit
        var request = LibraryQuery(scope: .shelf, kind: kind, search: trimmedQuery)
        request.searchMode = .text; request.favoritesOnly = pinnedOnly
        store.queryAsync(request, limit: limit) { [weak self] result in
            guard let self, self.generation == generation else { return }
            switch result {
            case let .success(records): self.hasMore = records.count == limit; self.show(records)
            case let .failure(error):
                self.notice = error.localizedDescription; self.hasMore = false
                // Rows of the previous query must not stay actionable.
                if self.selectsFirst { self.show([]) }
            }
            self.isLoading = false
            if let owed = self.owed { self.owed = nil; self.move(owed.delta, extending: owed.extending) }
            guard !self.isLoading else { return }
            // An action can start another load; the ones after it wait for that.
            while !self.isLoading, !self.waiting.isEmpty { self.waiting.removeFirst()() }
        }
    }

    private func show(_ records: [LibraryRecord]) {
        let previous = index(of: focusedID)
        if rows != records { rows = records }
        let live = Set(records.map(\.id))
        if !selectsFirst, let focusedID, live.contains(focusedID) {
            selectedIDs.formIntersection(live)
            if let anchorID, !live.contains(anchorID) { self.anchorID = focusedID }
            return
        }
        let position = selectsFirst ? 0 : previous ?? 0
        if selectsFirst { returnsToTop += 1 }
        selectsFirst = false
        selectOnly(records.isEmpty ? nil : records[min(position, records.count - 1)].id)
    }

    func loadMoreIfNeeded(_ id: UUID) {
        guard hasMore, !isLoading, let index = index(of: id), index >= rows.count - 20 else { return }
        limit += Self.pageSize; load()
    }
    func rowBecameVisible(_ id: UUID) {
        loadMoreIfNeeded(id)
        if let index = index(of: id), rows[index].kind == .link { onVisibleLinks?([id]) }
    }

    // MARK: Selection

    private func selectOnly(_ id: UUID?) {
        focusedID = id; anchorID = id; selectedIDs = id.map { [$0] } ?? []
    }
    func select(_ id: UUID, toggle: Bool = false) {
        guard index(of: id) != nil else { return }
        owed = nil
        guard toggle else { selectOnly(id); return }
        if selectedIDs.contains(id), selectedIDs.count > 1 {
            selectedIDs.remove(id)
            if focusedID == id { focusedID = actionIDs.first }
        } else { selectedIDs.insert(id); focusedID = id }
        anchorID = focusedID
    }
    /// Follows a batch rename without giving up the selection it works through.
    func focus(_ id: UUID) { if index(of: id) != nil { focusedID = id } }
    func move(_ delta: Int, extending: Bool = false) {
        if isLoading, selectsFirst {
            // The rows on screen are about to be replaced. The step belongs to
            // the new ones, unless the query or filter changes once more.
            let asked = restarts
            waiting.append { [weak self] in if let self, self.restarts == asked { self.move(delta, extending: extending) } }
            return
        }
        guard let current = index(of: focusedID) else { return }
        if let pending = owed { owed = (pending.delta + delta, extending); return }
        let target = current + delta, next = max(0, min(rows.count - 1, target))
        if extending {
            let anchor = index(of: anchorID) ?? current
            focusedID = rows[next].id
            selectedIDs = Set(rows[min(anchor, next)...max(anchor, next)].map(\.id))
        } else { selectOnly(rows[next].id) }
        if target > next, hasMore { owed = (target - next, extending) }
        if let focusedID { loadMoreIfNeeded(focusedID) }
    }
    func moveToBoundary(last: Bool) {
        guard let id = last ? rows.last?.id : rows.first?.id else { return }
        owed = nil; selectOnly(id); loadMoreIfNeeded(id)
    }

    // MARK: Items

    /// Copying never reorders the list: only a copy made in another app does.
    @discardableResult func copy(_ ids: [UUID]? = nil) -> Bool {
        let ids = ids ?? actionIDs
        guard !ids.isEmpty else { return false }
        return perform {
            let items = try LibraryTransfer.pasteboardItems(store.records(ids))
            guard ClipboardTransfer.write(items, to: pasteboard) else { throw ClipboardTransfer.Failure.unreadableImage }
            // The copy itself succeeded; a failed usage date must not undo that.
            try? store.markCopied(ids)
        }
    }
    func togglePin() {
        let ids = actionIDs
        guard !ids.isEmpty else { return }
        perform { try store.toggleFavorite(ids) }
    }
    func removeFromList(_ ids: [UUID]? = nil) {
        let ids = ids ?? actionIDs, removed = Set(ids)
        guard let last = rows.lastIndex(where: { removed.contains($0.id) }) else { return }
        let next = rows[(last + 1)...].first?.id ?? rows[..<last].last { !removed.contains($0.id) }?.id
        guard perform({ try store.removeFromShelf(ids) }) else { return }
        rows.removeAll { removed.contains($0.id) }
        selectOnly(next)
    }
    func undoRemoval() {
        var restored = [UUID]()
        guard perform({ restored = try store.undoShelfRemoval() }), !restored.isEmpty else { return }
        whenSettled { [weak self] in
            guard let self else { return }
            let live = self.rows.map(\.id).filter(Set(restored).contains)
            guard let first = live.first else { return }
            self.selectOnly(first); self.selectedIDs = Set(live)
        }
    }
    func dragItems(for id: UUID) -> [ShelfDragItem] {
        let ids = selectedIDs.contains(id) ? actionIDs : [id]
        var items = [ShelfDragItem]()
        perform { items = try LibraryTransfer.dragItems(store.records(ids), store: store) }
        return items
    }
    var showsKeys: Bool { firstSlot != nil }
    func showKeys(_ on: Bool) {
        let first = on ? max(0, firstVisibleIndex()) : nil
        if first != firstSlot { firstSlot = first }
    }
    /// The numbers stay with the rows on screen while the list scrolls.
    func listScrolled() { if showsKeys { showKeys(true) } }
    /// Counted from zero, like `id(atVisibleSlot:)`.
    func visibleSlot(of id: UUID) -> Int? {
        guard let firstSlot, let index = index(of: id), (0..<9).contains(index - firstSlot) else { return nil }
        return index - firstSlot
    }
    func id(atVisibleSlot slot: Int) -> UUID? {
        let index = max(0, firstVisibleIndex()) + slot
        return rows.indices.contains(index) ? rows[index].id : nil
    }
    @discardableResult private func perform(_ work: () throws -> Void) -> Bool {
        do { try work(); notice = nil; return true }
        catch { notice = error.localizedDescription; return false }
    }
}
