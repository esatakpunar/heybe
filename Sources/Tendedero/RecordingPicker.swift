import AppKit
import Carbon

/// Dims every screen and outlines the window under the pointer. Heybe does not
/// become the active app, so the windows look as they did.
@MainActor final class RecordingPicker {
    private(set) var overlays = [RecordingOverlay]()
    private let windows: [RecordingWindow]
    private var done: ((RecordingTarget?) -> Void)?
    private var resignObserver: NSObjectProtocol?
    /// The outlined window; nil stands for the whole screen under the pointer.
    private(set) var highlighted: RecordingWindow? { didSet { if highlighted != oldValue { refresh() } } }

    init(windows: [RecordingWindow], screens: [NSScreen] = NSScreen.screens, symbol: String = "record.circle", format: String = "", done: @escaping (RecordingTarget?) -> Void) {
        self.windows = windows; self.done = done
        overlays = screens.map { screen in
            let overlay = RecordingOverlay(screen: screen)
            overlay.view.picker = self; overlay.view.symbol = symbol; overlay.view.format = format
            return overlay
        }
    }
    func show() {
        let pointer = NSEvent.mouseLocation
        for overlay in overlays { overlay.orderFrontRegardless() }
        (overlays.first { $0.frame.contains(pointer) } ?? overlays.first)?.makeKey()
        if let overlay = overlays.first(where: { $0.frame.contains(pointer) }) { move(to: overlay.view.global(overlay.convertPoint(fromScreen: pointer))) }
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { if let self, !self.overlays.contains(where: \.isKeyWindow) { self.finish(nil) } } }
        }
        NSCursor.crosshair.set()
    }
    func close() {
        done = nil
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }; resignObserver = nil
        overlays.forEach { $0.orderOut(nil) }; overlays = []
        NSCursor.arrow.set()
    }
    /// The screen a click on the empty desktop would record.
    private(set) weak var pointed: RecordingOverlay? { didSet { if pointed !== oldValue { refresh() } } }
    func move(to point: CGPoint) {
        pointed = overlays.first { $0.view.screenFrame.contains(point) }
        highlighted = RecordingWindow.at(point, in: windows)
    }
    func next(backwards: Bool) {
        guard !windows.isEmpty else { return }
        let index = highlighted.flatMap(windows.firstIndex(of:))
        highlighted = windows[((index ?? (backwards ? 0 : -1)) + (backwards ? -1 : 1) + windows.count) % windows.count]
    }
    func choose(on overlay: RecordingOverlay) {
        finish(highlighted.map { .window($0.id) } ?? .area(overlay.view.screenFrame, display: overlay.display))
    }
    func choose(_ area: CGRect, on overlay: RecordingOverlay) { finish(.area(area, display: overlay.display)) }
    func finish(_ target: RecordingTarget?) {
        let done = done
        close(); done?(target)
    }
    private func refresh() { overlays.forEach { $0.view.needsDisplay = true } }
}

final class RecordingOverlay: NSPanel {
    let view: RecordingOverlayView
    let display: CGDirectDisplayID
    init(screen: NSScreen) {
        display = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
        view = RecordingOverlayView(screenFrame: CGDisplayBounds(display))
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        title = RecordingOverlayView.hint
        isReleasedWhenClosed = false; isOpaque = false; backgroundColor = .clear; hasShadow = false
        level = .screenSaver; hidesOnDeactivate = false; isMovable = false; acceptsMouseMovedEvents = true; animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = view; initialFirstResponder = view
    }
    override var canBecomeKey: Bool { true }
}

final class RecordingOverlayView: NSView {
    weak var picker: RecordingPicker?
    /// This screen, counted from the top left of the main one.
    let screenFrame: CGRect
    /// Tell a screenshot, a GIF and a video apart.
    var symbol = "record.circle", format = ""
    private var start: CGPoint?, area: CGRect?

    init(screenFrame: CGRect) {
        self.screenFrame = screenFrame
        super.init(frame: CGRect(origin: .zero, size: screenFrame.size))
        setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel(Self.hint)
    }
    required init?(coder: NSCoder) { nil }
    static var hint: String { L("Click a window or drag an area. Esc cancels.") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect], owner: self))
    }
    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    func global(_ windowPoint: NSPoint) -> CGPoint {
        let point = convert(windowPoint, from: nil)
        return CGPoint(x: point.x + screenFrame.minX, y: point.y + screenFrame.minY)
    }
    override func mouseMoved(with event: NSEvent) { NSCursor.crosshair.set(); picker?.move(to: global(event.locationInWindow)) }
    override func mouseDown(with event: NSEvent) { start = global(event.locationInWindow) }
    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let point = global(event.locationInWindow)
        guard area != nil || hypot(point.x - start.x, point.y - start.y) > 4 else { return }
        area = CGRect(x: min(start.x, point.x), y: min(start.y, point.y), width: abs(point.x - start.x), height: abs(point.y - start.y)).intersection(screenFrame)
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        guard let start, let picker, let overlay = window as? RecordingOverlay else { return }
        let point = global(event.locationInWindow), dragged = area != nil
        self.start = nil; area = nil; needsDisplay = true
        if !dragged { picker.move(to: point); picker.choose(on: overlay) }
        // A tiny drag was a slip: the choice stays open.
        else if let rect = RecordingArea.rect(from: start, to: point, in: screenFrame) { picker.choose(rect, on: overlay) }
    }
    override func keyDown(with event: NSEvent) {
        guard let picker, let overlay = window as? RecordingOverlay else { return }
        switch Int(event.keyCode) {
        case kVK_Escape: picker.finish(nil)
        case kVK_Return, kVK_ANSI_KeypadEnter, kVK_Space: picker.choose(on: overlay)
        case kVK_Tab: picker.next(backwards: event.modifierFlags.contains(.shift))
        default: break
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.35).setFill(); bounds.fill()
        let wholeScreen = picker?.pointed === window ? screenFrame.insetBy(dx: 2, dy: 2) : nil
        let chosen = area ?? picker?.highlighted?.frame ?? wholeScreen
        if let hole = chosen?.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY), hole.intersects(bounds) {
            let path = NSBezierPath(roundedRect: hole, xRadius: area == nil ? 10 : 0, yRadius: area == nil ? 10 : 0)
            NSGraphicsContext.current?.compositingOperation = .copy
            // Not fully clear: a clear pixel would let the click through.
            NSColor.systemBlue.withAlphaComponent(area == nil ? 0.12 : 0.02).setFill(); path.fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSColor.systemBlue.setStroke(); path.lineWidth = 3; path.stroke()
        }
        guard area == nil else { return }
        let text = NSMutableAttributedString(), icon = NSTextAttachment()
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 15, weight: .medium).applying(.init(paletteColors: [.white])))
        text.append(NSAttributedString(attachment: icon))
        text.append(NSAttributedString(string: "  " + (format.isEmpty ? "" : format + "   ") + Self.hint, attributes: [.font: NSFont.systemFont(ofSize: 15, weight: .medium), .foregroundColor: NSColor.white]))
        let size = text.size(), box = NSRect(x: bounds.midX - size.width / 2 - 16, y: bounds.maxY - 110, width: size.width + 32, height: size.height + 16)
        NSColor.black.withAlphaComponent(0.75).setFill(); NSBezierPath(roundedRect: box, xRadius: 10, yRadius: 10).fill()
        text.draw(at: NSPoint(x: box.minX + 16, y: box.minY + 8))
    }
}

/// A thin line around a recorded area. It lies outside, so it is not recorded.
@MainActor final class RecordingOutline {
    private static let width: CGFloat = 3
    let window: NSWindow
    init?(around rect: CGRect, display: CGDirectDisplayID) {
        // Around a whole screen it would not be visible.
        guard let main = NSScreen.screens.first, rect != CGDisplayBounds(display) else { return nil }
        let outer = rect.insetBy(dx: -Self.width - 1, dy: -Self.width - 1)
        window = NSWindow(contentRect: NSRect(x: outer.minX, y: main.frame.maxY - outer.maxY, width: outer.width, height: outer.height),
                          styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.isOpaque = false; window.backgroundColor = .clear; window.hasShadow = false
        window.level = .statusBar; window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let view = NSView(); view.wantsLayer = true
        view.layer?.borderWidth = Self.width; view.layer?.borderColor = NSColor.systemRed.cgColor
        window.contentView = view; window.orderFrontRegardless()
    }
    func close() { window.orderOut(nil) }
}

/// Screen Recording permission, asked for from the permissions window or when a capture starts.
@MainActor enum RecordingPermission {
    private static let askedKey = "recordingPermissionAsked"
    static func check(defaults: UserDefaults = .standard) -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        if askOnce(defaults) { return CGPreflightScreenCaptureAccess() }
        let alert = NSAlert()
        alert.messageText = L("Heybe needs permission to record the screen")
        alert.informativeText = L("Turn on Heybe under Privacy & Security → Screen Recording, then reopen Heybe. Nothing is recorded until you start it.")
        alert.addButton(withTitle: L("Open System Settings")); alert.addButton(withTitle: L("Cancel"))
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { openSettings() }
        return false
    }
    static func request(defaults: UserDefaults = .standard) {
        if !askOnce(defaults) { openSettings() }
    }
    /// macOS shows its own question once; after that only System Settings helps.
    private static func askOnce(_ defaults: UserDefaults) -> Bool {
        guard !defaults.bool(forKey: askedKey) else { return false }
        defaults.set(true, forKey: askedKey)
        _ = CGRequestScreenCaptureAccess(); return true
    }
    private static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") { NSWorkspace.shared.open(url) }
    }
}
