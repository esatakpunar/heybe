import AppKit
#if !STANDALONE_TESTS
import XCTest
@testable import Tendedero
#endif

/// Remappable keys after the shelves are gone: Library and previews only.
@MainActor final class QuickPanelSettingsTests: HistoryTestCase {
    private func key(_ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
            characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
    }
    private static let retired = ["switchShelf", "toggleShelves", "toggleLinks", "toggleTexts", "toggleImages"] + (1...9).map { "select\($0)" }

    func testRemovedShelfActionsAreGoneFromBindings() {
        for name in Self.retired { XCTAssertNil(KeyboardAction(rawValue: name), name) }
        XCTAssertEqual(Set(KeyboardContext.allCases), [.library, .imagePreview, .textPreview, .linkPreview, .imageMarkup])
        // Settings offers a row only for keys that do something somewhere.
        XCTAssertFalse(KeyboardAction.remappable.contains(.library)); XCTAssertFalse(KeyboardAction.remappable.contains(.searchShelf))
        XCTAssertTrue(KeyboardAction.remappable.allSatisfy { !$0.contexts.isEmpty && !$0.title.isEmpty && !$0.scopeTitle.isEmpty })
    }
    func testStoredShelfBindingsAreIgnored() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        // An older version bound shelf actions to keys Library also uses.
        let old = ["switchShelf": KeyShortcut(keyCode: 35, modifiers: 0, keyLabel: "P"), "select1": KeyShortcut(keyCode: 14, modifiers: 0, keyLabel: "E"),
                   "toggleTexts": KeyShortcut(keyCode: 3, modifiers: 0, keyLabel: "F"), "pin": KeyShortcut(keyCode: 5, modifiers: 0, keyLabel: "G")]
        f.defaults.set(try JSONEncoder().encode(old.mapValues { [$0] }), forKey: "contextKeyboardBindingsV1")
        let bindings = KeyboardBindings(defaults: f.defaults)
        XCTAssertEqual(bindings.action(for: key(14, "e"), in: .library), .editText)
        XCTAssertEqual(bindings.action(for: key(3, "f"), in: .library), .pinnedOnly)
        XCTAssertEqual(bindings.action(for: key(5, "g"), in: .library), .pin, "A real customization survives")
        XCTAssertNil(bindings.action(for: key(35, "p"), in: .library))
        // Free again: the old owner must not count as a conflict.
        XCTAssertNoThrow(try bindings.set([KeyShortcut(keyCode: 35, modifiers: 0, keyLabel: "P")], for: .tag))
        XCTAssertEqual(bindings.action(for: key(35, "p"), in: .library), .tag)
    }
    func testLibraryAndPreviewDefaultsAreUnchanged() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let bindings = KeyboardBindings(defaults: f.defaults)
        let expected: [(UInt16, String, [KeyboardContext: KeyboardAction])] = [
            (35, "p", [.library: .pin, .imagePreview: .pin, .textPreview: .pin, .linkPreview: .pin]),
            (1, "s", [.library: .trash, .imagePreview: .removeFromLine, .textPreview: .removeFromLine, .linkPreview: .removeFromLine]),
            (37, "l", [:]),
            (3, "f", [.library: .pinnedOnly, .imagePreview: .pinnedOnly, .textPreview: .pinnedOnly, .linkPreview: .pinnedOnly]),
            (14, "e", [.library: .editText, .textPreview: .editText]),
            (46, "m", [.library: .markup, .imagePreview: .markup, .imageMarkup: .markup]),
            (8, "c", [.library: .cropImage, .imagePreview: .cropImage, .imageMarkup: .cropImage]),
        ]
        for (code, text, actions) in expected {
            for context in KeyboardContext.allCases { XCTAssertEqual(bindings.action(for: key(code, text), in: context), actions[context], "\(text) \(context)") }
        }
    }
}
