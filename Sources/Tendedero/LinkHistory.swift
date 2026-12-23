import Combine
import Foundation

/// Links kept in the recent history. The store owns every change to them.
@MainActor final class LinkHistory: ObservableObject {
    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "linkClipboardEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "linkClipboardEnabled") }
    }
    @Published private(set) var entries = [LibraryRecord]()
    @Published var notice: String?
    let store: LibraryStore?
    private var subscription: AnyCancellable?
    init(store: LibraryStore?) {
        self.store = store
        reload()
        subscription = store?.$revision.dropFirst().sink { [weak self, weak store] _ in if store?.changedKinds.contains(.link) == true { self?.reload() } }
    }
    private func reload() {
        guard let store else { return }
        do {
            let values = try store.shelfItems(.link)
            if entries != values { entries = values }
        } catch { notice = error.localizedDescription }
    }
    @discardableResult func add(_ url: URL) -> LibraryRecord? {
        do { return try store?.captureLink(url) } catch { notice = error.localizedDescription; return nil }
    }
}
