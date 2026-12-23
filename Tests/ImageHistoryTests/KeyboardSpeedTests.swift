import AppKit
import Carbon
#if !STANDALONE_TESTS
import XCTest
@testable import Tendedero
#endif

@MainActor final class KeyboardSpeedTests: HistoryTestCase {
    private func key(_ code: UInt16, flags: NSEvent.ModifierFlags = [], text: String = "") -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text,
            isARepeat: false, keyCode: code)!
    }
    private func wait(_ predicate: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !predicate() && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(predicate(), "Keyboard speed fixture did not settle")
    }
    private func line(_ f: SyntheticFixture, store: LibraryStore) -> Line {
        Line(defaults: f.defaults, inbox: f.inbox, now: { f.date },
            copyImage: { _ in }, library: store)
    }
    private func populate(_ f: SyntheticFixture, store: LibraryStore, count: Int) throws {
        for i in 0..<count {
            let image = try store.captureImage(f.image())
            try store.update(image.id) { $0.note = "speed keep image \(i)" }
            _ = try store.captureText("speed keep note \(i)")
            _ = try store.captureLink(try XCTUnwrap(URL(string: "https://example.com/speed/keep/\(i)")))
            f.date.addTimeInterval(1)
        }
    }

    func testPasteAndBrowserOpenDefaultsAreUnambiguousAndLegacyOverrideRemainsIntentional() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let bindings = KeyboardBindings(defaults: f.defaults)
        for context in KeyboardContext.allCases {
            XCTAssertEqual(bindings.action(for: key(36, flags: .command), in: context), .paste)
            XCTAssertEqual(bindings.action(for: key(76, flags: .command), in: context), .paste)
            XCTAssertEqual(bindings.action(for: key(36), in: context), .copy)
        }
        XCTAssertEqual(bindings.action(for: key(31, flags: .command, text: "o"), in: .linkPreview), .open)
        XCTAssertEqual(bindings.action(for: key(31, flags: .command, text: "o"), in: .library), .open)
        do {
            try bindings.set([KeyShortcut(keyCode: 36, modifiers: cmdKey, keyLabel: "↩")], for: .open)
            XCTAssertTrue(false, "New conflicting mappings must be rejected rather than silently replacing Paste")
        } catch let error as KeyboardBindings.Conflict { XCTAssertEqual(error.action, .paste) }
        // Existing preferences predate Paste. Their explicit mapping must win
        // over a newly introduced default until the user changes it themselves.
        let legacy = ["open": [KeyShortcut(keyCode: 36, modifiers: cmdKey, keyLabel: "↩")]]
        f.defaults.set(try JSONEncoder().encode(legacy), forKey: "contextKeyboardBindingsV1")
        XCTAssertEqual(bindings.action(for: key(36, flags: .command), in: .linkPreview), .open)
        XCTAssertEqual(bindings.action(for: key(36, flags: .command), in: .library), .open)
        XCTAssertEqual(bindings.action(for: key(36, flags: .command), in: .imagePreview), .paste)
        try bindings.reset(.open)
        XCTAssertEqual(bindings.action(for: key(36, flags: .command), in: .linkPreview), .paste)
    }

    func testTextEditorCommandReturnFinishesBeforeBrowseCommandReturnCanPaste() throws {
        _ = NSApplication.shared
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let bindings = KeyboardBindings(defaults: f.defaults)
        let preview = TextPreview(text: "Original", keyboardBindings: bindings)
        defer { preview.window.close() }
        var pasted = 0, saved = [String]()
        preview.onSave = { saved.append($0); return true }
        preview.onKey = { event in
            guard bindings.action(for: event, in: .textPreview) == .paste else { return false }
            pasted += 1; return true
        }
        preview.beginEditing(); preview.textView.string = "Edited text"
        preview.textDidChange(Notification(name: NSText.didChangeNotification, object: preview.textView))
        XCTAssertFalse(preview.routeKey(key(18, text: "1")), "Digits remain text input while editing")
        XCTAssertFalse(preview.routeKey(key(1, text: "s")), "The shelf delete shortcut remains native text input")
        XCTAssertFalse(preview.routeKey(key(123)))
        XCTAssertTrue(preview.routeKey(key(36, flags: .command)))
        XCTAssertEqual(saved, ["Edited text"]); XCTAssertFalse(preview.isEditing)
        XCTAssertEqual(pasted, 0, "Finishing an edit cannot also paste into the previous app")
        XCTAssertTrue(preview.routeKey(key(36, flags: .command)))
        XCTAssertEqual(pasted, 1)
        try bindings.set([KeyShortcut(keyCode: 38, modifiers: cmdKey, keyLabel: "J")], for: .paste)
        XCTAssertFalse(preview.routeKey(key(36, flags: .command)), "A remapped Paste stops using Command-Return during browsing")
        XCTAssertTrue(preview.routeKey(key(38, flags: .command, text: "j")))
        XCTAssertEqual(pasted, 2)
        preview.beginEditing()
        XCTAssertTrue(preview.routeKey(key(76, flags: .command)), "Keypad Command-Enter still finishes the native editor")
        XCTAssertFalse(preview.isEditing); XCTAssertEqual(pasted, 2)
    }

    func testEditedPreviewOutsideSharedSearchResultsStillCopiesAndPastesDisplayedRecord() throws {
        _ = NSApplication.shared
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let store = try LibraryStore(defaults: f.defaults, inbox: f.inbox, now: { f.date })
        let edited = try XCTUnwrap(store.captureText("Synthetic original text"))
        let neighbor = try XCTUnwrap(store.captureText("Synthetic matching neighbor"))
        let unrelated = try XCTUnwrap(store.captureText("Unrelated untouched note"))
        let line = Line(defaults: f.defaults, inbox: f.inbox, now: { f.date }, library: store)
        let board = NSPasteboard(name: .init("local.clipboardline.edited-preview-paste.\(UUID())"))
        defer { board.releaseGlobally() }
        board.clearContents()
        let ownPID: pid_t = 900, targetPID: pid_t = 101, field = NSObject()
        var frontmost = targetPID, sent = [pid_t]()
        let environment = DirectPasteCoordinator.Environment(ownPID: ownPID,
            trusted: { true }, frontmostPID: { frontmost }, running: { $0 == targetPID },
            focusedField: { $0 == targetPID ? .init(identity: field, editable: true, secure: false) : nil },
            sameField: { $0.identity === $1.identity }, activate: { pid in frontmost = pid; return pid == targetPID },
            write: { ClipboardTransfer.write($0, to: board) }, sendPaste: { sent.append($0); return true },
            pause: { await Task.yield() })
        let coordinator = DirectPasteCoordinator(environment: environment)
        coordinator.captureTarget(); frontmost = ownPID
        let app = AppDelegate(line: line, watchesFiles: false, copyPasteboard: board, directPaste: coordinator)
        // No applicationDidFinishLaunching: this test creates no hotkeys,
        // clipboard watchers, status items or global event monitors.
        let model = try XCTUnwrap(app.panelModel)
        model.setQuery("synthetic"); settle(model); XCTAssertEqual(model.rows.count, 2)
        app.showPanelPreview(edited.id)
        let preview = try XCTUnwrap(app.textPreview), panel = try XCTUnwrap(app.previewWindow)
        defer { coordinator.cancel(); panel.close() }
        let draft = "Edited draft moved outside the current query"
        preview.beginEditing(); preview.textView.string = draft
        preview.textDidChange(Notification(name: NSText.didChangeNotification, object: preview.textView))
        XCTAssertTrue(preview.routeKey(key(36, flags: .command)))
        XCTAssertFalse(preview.isEditing)
        XCTAssertTrue(sent.isEmpty, "The first Command-Return saves the editor without pasting")
        settle(model); XCTAssertEqual(model.rows.map(\.id), [neighbor.id])
        XCTAssertFalse(app.previewSession?.hasCurrentItem ?? true)
        XCTAssertEqual(app.previewSession?.currentID, edited.id)
        XCTAssertTrue(app.previewWindow === panel); XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(preview.textView.string, draft)
        XCTAssertEqual(try store.item(edited.id)?.text, draft)

        XCTAssertTrue(preview.routeKey(key(8, flags: .command, text: "c")))
        XCTAssertEqual(board.string(forType: .string), draft, "Copy acts on the saved text still displayed, never its search-result neighbor")
        XCTAssertEqual(try store.item(neighbor.id)?.lastCopiedAt, neighbor.lastCopiedAt)
        XCTAssertTrue(panel.isVisible)
        XCTAssertTrue(preview.routeKey(key(36, flags: .command)))
        wait { sent.count == 1 }
        XCTAssertEqual(sent, [targetPID])
        XCTAssertEqual(board.string(forType: .string), draft)
        XCTAssertEqual(board.pasteboardItems?.count, 1)
        XCTAssertFalse(panel.isVisible); XCTAssertNil(app.previewSession)
        XCTAssertEqual(try store.item(neighbor.id)?.text, "Synthetic matching neighbor")
        XCTAssertEqual(try store.item(unrelated.id)?.text, "Unrelated untouched note")
    }




}
