import AppKit
import Combine
import SwiftUI

/// The clipboard history in one small panel over the current app. It takes the
/// keyboard without activating this app, so the paste target stays in front.
@MainActor final class QuickPanelWindow: NSPanel, NSTextFieldDelegate {
    static let size = NSSize(width: 640, height: 440)
    static let cornerRadius: CGFloat = 14

    let searchField = NSTextField()
    var onCommand: ((QuickPanelCommand) -> Void)?
    var onResignKey: (() -> Void)?
    var onBeforeMouseKeyFocus: (() -> Void)?
    private let model: QuickPanelModel
    private let reduceMotion: () -> Bool
    private var subscriptions = Set<AnyCancellable>()

    init(model: QuickPanelModel, capture: QuickPanelCapture = .init(),
         reduceMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }) {
        self.model = model; self.reduceMotion = reduceMotion
        super.init(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        title = L("Clipboard history")
        isReleasedWhenClosed = false; isOpaque = false; backgroundColor = .clear; hasShadow = true
        level = .floating; hidesOnDeactivate = false; isMovable = false
        // One window that comes to whichever Space is active, full screen included.
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]

        searchField.font = .systemFont(ofSize: 18)
        searchField.isBordered = false; searchField.drawsBackground = false; searchField.focusRingType = .none
        searchField.usesSingleLineMode = true; searchField.cell?.isScrollable = true
        searchField.placeholderString = L("Search clipboard history…")
        searchField.setAccessibilityLabel(L("Search clipboard history…"))
        searchField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        searchField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        searchField.delegate = self

        let backdrop = NSVisualEffectView(frame: NSRect(origin: .zero, size: Self.size))
        backdrop.material = .popover; backdrop.state = .active; backdrop.blendingMode = .behindWindow
        backdrop.maskImage = Self.mask
        let host = NSHostingView(rootView: QuickPanelView(model: model, searchField: searchField, capture: capture) { [weak self] in
            self?.onCommand?($0)
        })
        host.sizingOptions = []; host.frame = backdrop.bounds; host.autoresizingMask = [.width, .height]
        backdrop.addSubview(host); contentView = backdrop

        model.$query.sink { [weak self] query in
            guard let field = self?.searchField, field.stringValue != query else { return }
            field.stringValue = query
        }.store(in: &subscriptions)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    private static let mask: NSImage = {
        let radius = cornerRadius, side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) {
            NSColor.black.setFill(); NSBezierPath(roundedRect: $0, xRadius: radius, yRadius: radius).fill(); return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }()

    // MARK: Placement

    static func frame(in visible: NSRect) -> NSRect {
        let width = min(size.width, visible.width - 32), height = min(size.height, visible.height - 32)
        let y = visible.minY + visible.height * 0.56 - height / 2
        return NSRect(x: visible.midX - width / 2, y: min(y, visible.maxY - 16 - height), width: width, height: height)
    }
    static func screenUnderPointer() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first
    }

    func present(on screen: NSScreen?) {
        if let visible = (screen ?? Self.screenUnderPointer())?.visibleFrame { setFrame(Self.frame(in: visible), display: false) }
        let fades = !isVisible && !reduceMotion()
        alphaValue = fades ? 0 : 1
        makeKeyAndOrderFront(nil)
        guard fades else { return }
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; animator().alphaValue = 1 }
    }
    /// Leaves at once: a fading panel would still own the keyboard and take
    /// the ⌘V that follows a copy.
    func dismiss() { orderOut(nil) }

    func focusSearch() {
        if searchField.currentEditor() == nil { makeFirstResponder(searchField) }
    }

    // MARK: Input

    private var editor: NSTextView? { searchField.currentEditor() as? NSTextView }

    private func route(_ event: NSEvent) -> Bool {
        let state = QuickPanelKeyState(queryIsEmpty: searchField.stringValue.isEmpty,
            hasTextSelection: (editor?.selectedRange().length ?? 0) > 0, isComposing: editor?.hasMarkedText() == true)
        guard let command = QuickPanelKey.command(for: event, state: state) else { return false }
        onCommand?(command); return true
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        route(event) || super.performKeyEquivalent(with: event)
    }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, !isKeyWindow { onBeforeMouseKeyFocus?() }
        if event.type == .keyDown {
            if route(event) { return }
            // Clicking a row or a filter must not strand later typing.
            focusSearch()
        }
        super.sendEvent(event)
    }
    override func resignKey() { super.resignKey(); onResignKey?() }

    func controlTextDidChange(_ notification: Notification) { model.setQuery(searchField.stringValue) }
}
