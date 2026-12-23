import AppKit

enum QuickPanelCommand: Equatable {
    case move(Int, extending: Bool), filter(Int), copyAndClose, copy, paste, pasteText, copySlot(Int)
    case preview, edit, pin, pinnedOnly, remove, undo, library, settings, actions, openLink, cancel
}

struct QuickPanelKeyState {
    var queryIsEmpty: Bool
    var hasTextSelection: Bool
    /// An input method owns every key while it composes text.
    var isComposing: Bool
}

/// The panel's fixed keys. Anything that returns nil belongs to the search field.
enum QuickPanelKey {
    private static let digits: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
    private static let positions: [UInt16: String] = [8: "c", 6: "z", 16: "y", 35: "p", 37: "l", 43: ",", 40: "k", 31: "o", 3: "f", 14: "e"]

    /// Korean, Russian and similar layouts report their own letter unless
    /// Command is taken into account. The key's position is the last resort.
    private static func latinCharacter(_ event: NSEvent) -> String? {
        [event.characters, event.charactersIgnoringModifiers].lazy.compactMap { $0?.lowercased() }
            .first { !$0.isEmpty && $0.unicodeScalars.allSatisfy { (0x21...0x7E).contains($0.value) } } ?? positions[event.keyCode]
    }

    static func command(for event: NSEvent, state: QuickPanelKeyState) -> QuickPanelCommand? {
        guard event.type == .keyDown, !state.isComposing else { return nil }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch (event.keyCode, flags) {
        case (126, []): return .move(-1, extending: false)
        case (125, []): return .move(1, extending: false)
        case (126, .shift): return .move(-1, extending: true)
        case (125, .shift): return .move(1, extending: true)
        case (48, []): return .filter(1)
        case (48, .shift): return .filter(-1)
        case (36, []), (76, []): return .copyAndClose
        case (36, .command), (76, .command): return .paste
        case (36, [.command, .shift]), (76, [.command, .shift]): return .pasteText
        case (51, .command): return .remove
        case (53, []): return .cancel
        case (49, []): return state.queryIsEmpty ? .preview : nil
        default: break
        }
        // Letters and punctuation follow the typed character: the comma key,
        // for one, sits elsewhere on a Turkish keyboard.
        let character = latinCharacter(event)
        if flags == [.command, .shift] { return character == "f" ? .pinnedOnly : nil }
        guard flags == .command else { return nil }
        if let slot = digits.firstIndex(of: event.keyCode) { return .copySlot(slot) }
        switch character {
        case "c": return state.hasTextSelection ? nil : .copy
        case "z": return state.queryIsEmpty ? .undo : nil
        case "y": return .preview
        case "e": return .edit
        case "p": return .pin
        case "l": return .library
        case ",": return .settings
        case "k": return .actions
        case "o": return .openLink
        default: return nil
        }
    }
}
