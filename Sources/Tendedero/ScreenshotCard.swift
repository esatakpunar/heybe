import AppKit

/// What happens after a screenshot while Heybe handles them. Both start on.
struct ScreenshotCardSettings {
    let defaults: UserDefaults
    private static let cardKey = "screenshotCard", copyKey = "screenshotAutoCopy"

    var showsCard: Bool {
        get { defaults.object(forKey: Self.cardKey) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Self.cardKey) }
    }
    var copiesAutomatically: Bool {
        get { defaults.object(forKey: Self.copyKey) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Self.copyKey) }
    }
}

/// The small preview in the corner after a screenshot. It stands in for the
/// macOS thumbnail, which would hold the file back for several seconds.
/// It never takes the keyboard, so typing in the current app goes on.
@MainActor final class ScreenshotCard {
    static let size = NSSize(width: 264, height: 214)
    static let margin: CGFloat = 16
    static let defaultLifetime: TimeInterval = 6

    let itemID: UUID
    let window: NSPanel
    let status = NSTextField(labelWithString: "")
    let copyButton = CardButton(title: L("Copy"))
    let editButton = CardButton(title: L("Edit"))
    let textButton = CardButton(title: L("Copy text"))
    let gifButton = CardButton(title: L("Copy GIF"))
    let trimButton = CardButton(title: L("Trim"))
    let closeButton = CardButton(symbol: "xmark.circle.fill", label: L("Dismiss"))
    var onOpen: () -> Void = {}
    var onCopy: () -> Void = {}
    var onCopyText: () -> Void = {}
    var onCopyGIF: () -> Void = {}
    var onTrim: () -> Void = {}
    var onClose: () -> Void = {}

    private let lifetime: TimeInterval
    private let pointerInside: (() -> Bool)?
    private var timer: Timer?
    private var isDragging = false
    private var isClosed = false

    init(itemID: UUID, fileURL: URL, image: NSImage?, isRecording: Bool, copied: Bool,
         lifetime: TimeInterval = ScreenshotCard.defaultLifetime, pointerInside: (() -> Bool)? = nil) {
        self.itemID = itemID; self.lifetime = lifetime; self.pointerInside = pointerInside
        window = ScreenshotCardPanel(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
        window.title = L("Screenshot preview")
        window.isReleasedWhenClosed = false; window.isOpaque = false; window.backgroundColor = .clear; window.hasShadow = true
        window.level = .floating; window.hidesOnDeactivate = false; window.isMovable = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        // Asks macOS to leave the card out of the next screenshot.
        window.sharingType = .none

        let backdrop = NSVisualEffectView(frame: NSRect(origin: .zero, size: Self.size))
        backdrop.material = .popover; backdrop.state = .active; backdrop.blendingMode = .behindWindow
        backdrop.wantsLayer = true; backdrop.layer?.cornerRadius = 12; backdrop.layer?.masksToBounds = true

        let picture = ScreenshotCardImage(fileURL: fileURL, image: image)
        picture.setAccessibilityLabel(isRecording ? L("Quick Look") : L("Edit"))
        picture.onClick = { [weak self] in self?.onOpen() }
        picture.onDrag = { [weak self] phase in self?.drag(phase) }
        copyButton.onPress = { [weak self] in self?.onCopy() }
        editButton.onPress = { [weak self] in self?.onOpen() }
        textButton.onPress = { [weak self] in self?.onCopyText() }
        closeButton.onPress = { [weak self] in self?.dismiss() }
        gifButton.onPress = { [weak self] in self?.onCopyGIF() }
        trimButton.onPress = { [weak self] in self?.onTrim() }
        copyButton.isHidden = copied
        if isRecording { copyButton.title = L("Copy video") } else { gifButton.isHidden = true; trimButton.isHidden = true }
        editButton.isHidden = isRecording; textButton.isHidden = isRecording
        status.font = .systemFont(ofSize: 11); status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if copied { status.stringValue = L("Copied") }

        let buttons = NSStackView(views: [gifButton, copyButton, trimButton, editButton, textButton])
        buttons.spacing = 6
        for view in [picture, status, buttons, closeButton] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false; backdrop.addSubview(view)
        }
        NSLayoutConstraint.activate([
            picture.topAnchor.constraint(equalTo: backdrop.topAnchor, constant: 10),
            picture.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor, constant: 10),
            picture.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor, constant: -10),
            picture.bottomAnchor.constraint(equalTo: status.topAnchor, constant: -6),
            status.leadingAnchor.constraint(equalTo: picture.leadingAnchor),
            status.trailingAnchor.constraint(equalTo: picture.trailingAnchor),
            status.heightAnchor.constraint(equalToConstant: 14),
            status.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -6),
            buttons.leadingAnchor.constraint(equalTo: picture.leadingAnchor),
            buttons.trailingAnchor.constraint(lessThanOrEqualTo: picture.trailingAnchor),
            buttons.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor, constant: -10),
            closeButton.topAnchor.constraint(equalTo: backdrop.topAnchor, constant: 6),
            closeButton.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor, constant: -6)
        ])
        window.contentView = backdrop
    }

    static func frame(in visible: NSRect) -> NSRect {
        NSRect(x: visible.maxX - size.width - margin, y: visible.minY + margin, width: size.width, height: size.height)
    }
    func present(on screen: NSScreen?) {
        if let visible = screen?.visibleFrame { window.setFrame(Self.frame(in: visible), display: false) }
        window.orderFrontRegardless(); restartTimer()
    }
    func report(_ message: String) { status.stringValue = message; restartTimer() }
    func showCopied() { copyButton.isHidden = true; report(L("Copied")) }

    func dismiss() {
        guard !isClosed else { return }
        isClosed = true; timer?.invalidate(); timer = nil
        window.orderOut(nil); onClose()
    }

    private func restartTimer(after delay: TimeInterval? = nil) {
        timer?.invalidate()
        guard !isClosed else { return }
        let timer = Timer(timeInterval: delay ?? lifetime, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.expire() }
        }
        RunLoop.main.add(timer, forMode: .common); self.timer = timer
    }
    private func expire() {
        let inside = pointerInside?() ?? window.frame.contains(NSEvent.mouseLocation)
        // Leave a moment to come back after the pointer slips off.
        if inside || isDragging { restartTimer(after: min(lifetime, 1.5)) } else { dismiss() }
    }
    private func drag(_ phase: ScreenshotCardImage.Drag) {
        switch phase {
        case .began: isDragging = true
        case let .ended(delivered): isDragging = false; if delivered { dismiss() } else { restartTimer() }
        }
    }
}

private final class ScreenshotCardPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Works on the first click, although the card is never the active window.
final class CardButton: NSButton {
    var onPress: () -> Void = {}
    convenience init(title: String) {
        self.init(frame: .zero)
        self.title = title; bezelStyle = .rounded; controlSize = .small; font = .systemFont(ofSize: 11)
        target = self; action = #selector(press)
    }
    convenience init(symbol: String, label: String) {
        self.init(frame: .zero)
        // Solid colors keep it readable on top of any picture.
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(.init(paletteColors: [.white, .darkGray]).applying(.init(pointSize: 15, weight: .regular)))
        imagePosition = .imageOnly; isBordered = false; toolTip = label; setAccessibilityLabel(label)
        target = self; action = #selector(press)
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    @objc private func press() { onPress() }
}

/// The picture itself: a click opens it, a drag hands the file to another app.
private final class ScreenshotCardImage: NSView, NSDraggingSource {
    enum Drag { case began, ended(delivered: Bool) }
    var onClick: () -> Void = {}
    var onDrag: (Drag) -> Void = { _ in }
    private let fileURL: URL
    private let image: NSImage?
    private var down: NSPoint?

    init(fileURL: URL, image: NSImage?) {
        self.fileURL = fileURL; self.image = image
        super.init(frame: .zero)
        setAccessibilityElement(true); setAccessibilityRole(.button)
    }
    required init?(coder: NSCoder) { nil }

    private var imageRect: NSRect {
        guard let size = image?.size, size.width > 0, size.height > 0 else { return bounds }
        let scale = min(1, bounds.width / size.width, bounds.height / size.height)
        let fitted = NSSize(width: size.width * scale, height: size.height * scale)
        return NSRect(x: bounds.midX - fitted.width / 2, y: bounds.midY - fitted.height / 2, width: fitted.width, height: fitted.height)
    }
    override func draw(_ dirtyRect: NSRect) {
        let rect = imageRect
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).addClip()
        image?.draw(in: rect)
        NSGraphicsContext.restoreGraphicsState()
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { onClick(); return true }
    override func mouseDown(with event: NSEvent) { down = event.locationInWindow }
    override func mouseUp(with event: NSEvent) {
        guard down != nil else { return }
        down = nil
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick() }
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start = down, hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 4,
              FileManager.default.fileExists(atPath: fileURL.path) else { return }
        down = nil
        let item = NSDraggingItem(pasteboardWriter: fileURL as NSURL)
        item.setDraggingFrame(imageRect, contents: image)
        onDrag(.began)
        beginDraggingSession(with: [item], event: event, source: self).animatesToStartingPositionsOnCancelOrFail = true
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        onDrag(.ended(delivered: !operation.isEmpty))
    }
}
