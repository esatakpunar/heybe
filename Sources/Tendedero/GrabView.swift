import AppKit

/// Library cards: a press selects at once, a second click previews, and a drag
/// offers every selected item to other apps as real files.
final class GrabView: NSView, NSDraggingSource {
    var payloadProvider: (() -> [ShelfDragItem])?
    var onClick: (NSEvent.ModifierFlags) -> Void = { _ in }
    var onDoubleClick: () -> Void = {}
    private var downPoint: NSPoint?
    private var startedDrag = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { downPoint = nil; onDoubleClick(); return }
        onClick(event.modifierFlags)
        downPoint = event.locationInWindow; startedDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = downPoint, !startedDrag else { return }
        let point = event.locationInWindow
        guard hypot(point.x - start.x, point.y - start.y) > 4 else { return }
        let items = payloadProvider?() ?? []
        guard !items.isEmpty else { return }
        startedDrag = true
        let session = beginDraggingSession(with: draggingItems(for: items), event: event, source: self)
        session.draggingFormation = .stack
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    override func mouseUp(with event: NSEvent) { downPoint = nil }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        startedDrag = false; downPoint = nil
    }

    func draggingItems(for values: [ShelfDragItem]) -> [NSDraggingItem] {
        values.enumerated().map { index, value in
            let item = NSDraggingItem(pasteboardWriter: value.writer)
            item.setDraggingFrame(bounds.offsetBy(dx: CGFloat(min(index, 5) * 5), dy: CGFloat(-min(index, 5) * 5)),
                contents: value.image ?? NSImage(systemSymbolName: "doc", accessibilityDescription: nil))
            return item
        }
    }
}
