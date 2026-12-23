import AppKit
#if !STANDALONE_TESTS
import XCTest
@testable import Tendedero
#endif

@MainActor func panelKey(_ code: UInt16, _ characters: String = "", _ flags: NSEvent.ModifierFlags = [], window: NSWindow? = nil) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window?.windowNumber ?? 0, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
}

@MainActor final class QuickPanelKeyTests: HistoryTestCase {
    private func state(empty: Bool = true, selected: Bool = false, composing: Bool = false) -> QuickPanelKeyState {
        .init(queryIsEmpty: empty, hasTextSelection: selected, isComposing: composing)
    }
    private func command(_ event: NSEvent, _ state: QuickPanelKeyState? = nil) -> QuickPanelCommand? {
        QuickPanelKey.command(for: event, state: state ?? self.state())
    }
    private let digits: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]

    func testEveryDocumentedKey() {
        let table: [(NSEvent, QuickPanelCommand)] = [
            (panelKey(126, "\u{F700}", [.function, .numericPad]), .move(-1, extending: false)),
            (panelKey(125, "\u{F701}", [.function, .numericPad]), .move(1, extending: false)),
            (panelKey(126, "\u{F700}", [.shift, .function]), .move(-1, extending: true)),
            (panelKey(125, "\u{F701}", [.shift, .function]), .move(1, extending: true)),
            (panelKey(48, "\t"), .filter(1)), (panelKey(48, "\u{19}", .shift), .filter(-1)),
            (panelKey(36, "\r"), .copyAndClose), (panelKey(76, "\u{3}"), .copyAndClose),
            (panelKey(36, "\r", .command), .paste), (panelKey(76, "\u{3}", .command), .paste),
            (panelKey(8, "c", .command), .copy), (panelKey(16, "y", .command), .preview),
            (panelKey(49, " "), .preview), (panelKey(35, "p", .command), .pin),
            (panelKey(3, "F", [.command, .shift]), .pinnedOnly), (panelKey(51, "\u{7F}", .command), .remove),
            (panelKey(6, "z", .command), .undo), (panelKey(37, "l", .command), .library),
            (panelKey(43, ",", .command), .settings), (panelKey(40, "k", .command), .actions),
            (panelKey(14, "e", .command), .edit), (panelKey(36, "\r", [.command, .shift]), .pasteText), (panelKey(76, "\u{3}", [.command, .shift]), .pasteText),
            (panelKey(31, "o", .command), .openLink), (panelKey(53, "\u{1B}"), .cancel)
        ]
        for (event, expected) in table { XCTAssertEqual(command(event), expected) }
        for (slot, code) in digits.enumerated() { XCTAssertEqual(command(panelKey(code, "\(slot + 1)", .command)), .copySlot(slot)) }
    }
    func testTurkishCommaKeyOpensSettingsAndCapsLockIsIgnored() {
        XCTAssertEqual(command(panelKey(42, ",", .command)), .settings)
        XCTAssertEqual(command(panelKey(35, "P", [.command, .capsLock])), .pin)
    }
    func testSpacePreviewsOnlyWithEmptyQuery() {
        XCTAssertNil(command(panelKey(49, " "), state(empty: false)))
        XCTAssertEqual(command(panelKey(16, "y", .command), state(empty: false)), .preview)
    }
    func testCommandCLeavesSelectedSearchTextToEditor() {
        XCTAssertNil(command(panelKey(8, "c", .command), state(empty: false, selected: true)))
        XCTAssertEqual(command(panelKey(8, "c", .command), state(empty: false)), .copy)
    }
    func testCommandZUndoesRemovalOnlyWithEmptyQuery() {
        XCTAssertNil(command(panelKey(6, "z", .command), state(empty: false)))
    }
    func testComposingTextOwnsEveryKey() {
        for event in [panelKey(36, "\r"), panelKey(49, " "), panelKey(125), panelKey(126), panelKey(48, "\t"), panelKey(53), panelKey(36, "\r", .command)] {
            XCTAssertNil(command(event, state(composing: true)))
        }
    }
    func testTypingAndEditingKeysAreNeverCommands() {
        for (code, text) in [(35, "p"), (1, "s"), (37, "l"), (3, "f"), (18, "1"), (51, "\u{7F}"), (123, "\u{F702}"), (124, "\u{F703}")] {
            XCTAssertNil(command(panelKey(UInt16(code), text)))
        }
        for (code, text) in [(0, "a"), (9, "v"), (7, "x"), (125, "\u{F701}")] { XCTAssertNil(command(panelKey(UInt16(code), text, .command))) }
        XCTAssertNil(command(panelKey(125, "\u{F701}", .option)))
    }
    func testCommandLettersWorkOnNonLatinLayouts() {
        func key(_ code: UInt16, _ characters: String, _ plain: String, _ flags: NSEvent.ModifierFlags = .command) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                characters: characters, charactersIgnoringModifiers: plain, isARepeat: false, keyCode: code)!
        }
        XCTAssertEqual(command(key(40, "k", "ㅏ")), .actions); XCTAssertEqual(command(key(8, "c", "с")), .copy)
        XCTAssertEqual(command(key(35, "ㅔ", "ㅔ")), .pin, "The key's position decides when no Latin letter is reported")
        XCTAssertEqual(command(key(3, "f", "ㄹ", [.command, .shift])), .pinnedOnly)
        XCTAssertNil(command(key(43, ";", ";")), "A Latin layout is never second-guessed")
    }
}
