import AppKit

/// The panel keys worth teaching. The panel's keys are fixed (see QuickPanelKey).
enum TaughtShortcut: String, CaseIterable {
    case open, copy, paste, pasteText, copySlot, copyOnly, preview, edit, actions
    case pin, pinnedOnly, remove, undo, filter, openLink, library, settings

    init?(_ command: QuickPanelCommand) {
        switch command {
        case .copyAndClose: self = .copy
        case .copy: self = .copyOnly
        case .copySlot: self = .copySlot
        case .paste: self = .paste
        case .pasteText: self = .pasteText
        case .preview: self = .preview
        case .edit: self = .edit
        case .actions: self = .actions
        case .pin: self = .pin
        case .pinnedOnly: self = .pinnedOnly
        case .remove: self = .remove
        case .undo: self = .undo
        case .filter: self = .filter
        case .openLink: self = .openLink
        case .library: self = .library
        case .settings: self = .settings
        case .move, .cancel: return nil
        }
    }

    /// Nil while the global shortcut is turned off.
    var key: String? {
        switch self {
        case .open: Shortcut.current?.display
        case .copy: "↵"
        case .paste: "⌘↵"
        case .pasteText: "⇧⌘↵"
        case .copySlot: "⌘1–9"
        case .copyOnly: "⌘C"
        case .preview: "Space"
        case .edit: "⌘E"
        case .actions: "⌘K"
        case .pin: "⌘P"
        case .pinnedOnly: "⇧⌘F"
        case .remove: "⌘⌫"
        case .undo: "⌘Z"
        case .filter: "Tab"
        case .openLink: "⌘O"
        case .library: "⌘L"
        case .settings: "⌘,"
        }
    }
    var title: String {
        switch self {
        case .open: L("Show or hide the panel")
        case .copy: L("Copy")
        case .paste: L("Paste")
        case .pasteText: L("Paste text from image")
        case .copySlot: L("Copy that row")
        case .copyOnly: L("Copy, keep the panel open")
        case .preview: L("Preview")
        case .edit: L("Edit")
        case .actions: L("Actions")
        case .pin: L("Pin favorite")
        case .pinnedOnly: L("Show pinned items")
        case .remove: L("Remove from list")
        case .undo: L("Undo remove from list")
        case .filter: L("Next type")
        case .openLink: L("Open in browser")
        case .library: L("Library")
        case .settings: L("Settings")
        }
    }
    /// The panel is gone before a tip could be read.
    var closesPanel: Bool {
        switch self {
        case .copy, .copySlot, .paste, .pasteText, .openLink, .library, .settings: true
        default: false
        }
    }
}

/// Teaches a key right after the same thing was done without it, and stops once
/// the key is in use. Only the number of uses is stored, never what was copied.
@MainActor final class ShortcutCoach {
    static let usesToLearn = 3
    /// Someone who keeps ignoring a tip prefers the mouse.
    static let mostShowings = 8
    private static let enabledKey = "shortcutTips", usesKey = "shortcutUses", showingsKey = "shortcutTipShowings"
    private let defaults: UserDefaults
    private var waiting: TaughtShortcut?
    private var showedTip = false

    init(defaults: UserDefaults) { self.defaults = defaults }

    var isEnabled: Bool {
        get { defaults.object(forKey: Self.enabledKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Self.enabledKey) }
    }
    func uses(_ shortcut: TaughtShortcut) -> Int { count(shortcut, Self.usesKey) }
    func isLearned(_ shortcut: TaughtShortcut) -> Bool { uses(shortcut) >= Self.usesToLearn }

    func recordUse(_ shortcut: TaughtShortcut) {
        // Counting further would only keep a record of habits.
        guard isEnabled, !isLearned(shortcut) else { return }
        increase(shortcut, Self.usesKey)
    }

    /// Returns the tip to show in the panel that is opening, if one waits.
    @discardableResult func startOpening(fromMenu: Bool) -> TaughtShortcut? {
        showedTip = false
        let next = waiting ?? (fromMenu ? .open : nil)
        waiting = nil
        return next.flatMap(show)
    }
    /// Returns the tip when it can show now. Otherwise it waits for the next opening.
    @discardableResult func suggest(_ shortcut: TaughtShortcut) -> TaughtShortcut? {
        guard canTeach(shortcut) else { return nil }
        guard !shortcut.closesPanel, !showedTip else { waiting = shortcut; return nil }
        return show(shortcut)
    }

    private func canTeach(_ shortcut: TaughtShortcut) -> Bool {
        isEnabled && shortcut.key != nil && !isLearned(shortcut) && count(shortcut, Self.showingsKey) < Self.mostShowings
    }
    private func show(_ shortcut: TaughtShortcut) -> TaughtShortcut? {
        guard canTeach(shortcut) else { return nil }
        showedTip = true; increase(shortcut, Self.showingsKey)
        return shortcut
    }
    private func count(_ shortcut: TaughtShortcut, _ key: String) -> Int { defaults.dictionary(forKey: key)?[shortcut.rawValue] as? Int ?? 0 }
    private func increase(_ shortcut: TaughtShortcut, _ key: String) {
        var values = defaults.dictionary(forKey: key) ?? [:]
        values[shortcut.rawValue] = count(shortcut, key) + 1
        defaults.set(values, forKey: key)
    }
}
