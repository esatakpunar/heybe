import AppKit

/// The questions around protected items.
@MainActor enum ProtectedItemPrompts {
    static func name(suggestion: String) -> String? {
        let field = NSTextField(string: suggestion); field.frame = NSRect(x: 0, y: 0, width: 300, height: 24)
        field.placeholderString = L("Server password"); field.setAccessibilityLabel(L("Name"))
        var problem: String?
        while true {
            let answer = run(L("Hide this content?"), [L("Only the name stays visible. Showing, copying or pasting the content asks for Touch ID or your Mac password."),
                L("Copies made before now can remain in backups and other clipboard apps."), problem].compactMap { $0 }.joined(separator: "\n\n"),
                accessory: field, buttons: [L("Hide"), L("Cancel")])
            guard answer == .alertFirstButtonReturn else { return nil }
            do { return try LibraryStore.validItemName(field.stringValue) } catch { problem = error.localizedDescription }
        }
    }
    /// Shown once. Copying it goes through the protected clipboard, so the code
    /// does not land in the history of any clipboard app that respects the marker.
    static func confirmRecoveryCode(_ code: String, clipboard: ProtectedClipboard) -> Bool {
        run(recoveryCodeAlert(code, clipboard: clipboard)) == .alertFirstButtonReturn
    }
    static func recoveryCodeAlert(_ code: String, clipboard: ProtectedClipboard) -> NSAlert {
        let groups = code.split(separator: "-").map(String.init)
        let label = NSTextField(labelWithString: groups.prefix(4).joined(separator: "-") + "\n" + groups.dropFirst(4).joined(separator: "-"))
        label.font = .monospacedSystemFont(ofSize: 18, weight: .medium); label.alignment = .center; label.maximumNumberOfLines = 2
        label.setAccessibilityLabel(code)
        let copy = ClosureButton(title: L("Copy code")) {
            if ClipboardTransfer.write(ProtectedClipboard.items(ProtectedContent(kind: .text, text: code))) { clipboard.clearLater(.general) }
        }
        let stack = NSStackView(views: [label, copy]); stack.orientation = .vertical; stack.spacing = 10
        // The alert shrinks a bare stack to its content and leaves it at the left.
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 90))
        stack.translatesAutoresizingMaskIntoConstraints = false; accessory.addSubview(stack)
        NSLayoutConstraint.activate([stack.centerXAnchor.constraint(equalTo: accessory.centerXAnchor), stack.centerYAnchor.constraint(equalTo: accessory.centerYAnchor)])
        return alert(L("Save your recovery code"), L("This Mac's security chip locks your protected items. If you move to a new Mac or erase this one, only this code can open them. Keep it somewhere else, such as a password manager or on paper. It is shown only once."),
            accessory: accessory, buttons: [L("I saved the code"), L("Cancel")])
    }
    static func recoveryCode() -> String? {
        let (alert, field) = recoveryCodeEntryAlert()
        return run(alert) == .alertFirstButtonReturn ? field.stringValue : nil
    }
    static func recoveryCodeEntryAlert() -> (NSAlert, NSTextField) {
        let field = NSTextField(string: ""); field.frame = NSRect(x: 0, y: 0, width: 360, height: 24)
        field.placeholderString = "XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX"; field.setAccessibilityLabel(L("Recovery code"))
        return (alert(L("Enter your recovery code"), L("Use this after moving to a new Mac or erasing this one."), accessory: field, buttons: [L("Unlock"), L("Cancel")]), field)
    }
    static func inform(_ message: String, _ detail: String = "") { _ = run(message, detail, accessory: nil, buttons: [L("OK")]) }

    private static func run(_ title: String, _ text: String, accessory: NSView?, buttons: [String]) -> NSApplication.ModalResponse {
        run(alert(title, text, accessory: accessory, buttons: buttons))
    }
    static func alert(_ title: String, _ text: String, accessory: NSView?, buttons: [String]) -> NSAlert {
        let alert = NSAlert(); alert.messageText = title; alert.informativeText = text; alert.accessoryView = accessory
        for button in buttons { alert.addButton(withTitle: button) }
        if let field = accessory as? NSTextField { alert.window.initialFirstResponder = field }
        return alert
    }
    private static func run(_ alert: NSAlert) -> NSApplication.ModalResponse {
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal()
    }
}

private final class ClosureButton: NSButton {
    private var work: () -> Void = {}
    convenience init(title: String, work: @escaping () -> Void) {
        self.init(title: title, target: nil, action: nil)
        self.work = work; target = self; action = #selector(run)
    }
    @objc private func run() { work() }
}

/// Shows one opened item. It leaves the screen as soon as another window or
/// app takes over, and stays out of screen sharing where macOS allows that.
@MainActor final class ProtectedItemWindow: NSPanel, NSWindowDelegate {
    var onCopy: (() -> Void)?
    /// True when the user closed it, false when another window took over.
    var onClose: ((Bool) -> Void)?
    private var lostFocus = false
    private let copyButton: NSButton
    private let textView = NSTextView()

    init(title: String, text: String) {
        copyButton = NSButton(title: L("Copy"), target: nil, action: nil)
        super.init(contentRect: NSRect(x: 0, y: 0, width: 420, height: 220), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        self.title = title; isReleasedWhenClosed = false; level = .floating; sharingType = .none; hidesOnDeactivate = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        // Selecting would allow a plain copy that other clipboard apps record.
        textView.string = text; textView.isEditable = false; textView.isSelectable = false; textView.drawsBackground = false
        textView.font = .monospacedSystemFont(ofSize: 14, weight: .regular); textView.textContainerInset = NSSize(width: 12, height: 12)
        textView.autoresizingMask = [.width]; textView.isVerticallyResizable = true
        let scroll = NSScrollView(); scroll.documentView = textView; scroll.hasVerticalScroller = true; scroll.drawsBackground = false
        copyButton.target = self; copyButton.action = #selector(copyContent); copyButton.keyEquivalent = "c"; copyButton.keyEquivalentModifierMask = .command
        let stack = NSStackView(views: [scroll, copyButton]); stack.orientation = .vertical; stack.alignment = .trailing; stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 12, right: 12)
        contentView = stack; delegate = self
    }
    func present(over parent: NSWindow?) {
        if let frame = parent?.frame { setFrameOrigin(NSPoint(x: frame.midX - self.frame.width / 2, y: frame.midY - self.frame.height / 2)) } else { center() }
        makeKeyAndOrderFront(nil)
        textView.frame.size.width = textView.enclosingScrollView?.contentSize.width ?? 0
    }
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { close() }
    @objc private func copyContent() { onCopy?(); copyButton.title = L("Copied") }
    func windowDidResignKey(_ notification: Notification) { lostFocus = true; close() }
    func windowWillClose(_ notification: Notification) {
        textView.string = ""
        let done = onClose; onClose = nil; done?(!lostFocus)
    }
}
