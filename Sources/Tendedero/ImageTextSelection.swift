import AppKit
import VisionKit

/// Lets the pointer select text inside a displayed image, as in Photos. It
/// reads the image as shown, so cropped and pixelated parts have no text.
@MainActor final class ImageTextSelection: NSView {
    private let overlay = ImageAnalysisOverlayView()
    private let analyzer = ImageAnalyzer()
    private var task: Task<Void, Never>?
    private var generation = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        overlay.preferredInteractionTypes = .textSelection
        overlay.isSupplementaryInterfaceHidden = true
        overlay.frame = bounds; overlay.autoresizingMask = [.width, .height]; addSubview(overlay)
    }
    required init?(coder: NSCoder) { fatalError() }

    var transcript: String { overlay.analysis?.transcript ?? "" }
    var selectedText: String? {
        guard overlay.hasActiveTextSelection else { return nil }
        let text = overlay.selectedText
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
    }
    /// Only the text itself takes the pointer. Everywhere else the image pans,
    /// zooms and moves its window as before.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview, overlay.analysis != nil else { return nil }
        // The overlay is not flipped, yet it measures this point from the top.
        let place = overlay.convert(point, from: superview)
        guard overlay.hasText(at: NSPoint(x: place.x, y: overlay.bounds.height - place.y)) else { return nil }
        return super.hitTest(point)
    }
    func select(_ text: String) {
        if let range = overlay.text.range(of: text) { overlay.selectedRanges = [range] }
    }
    func resetSelection() { if overlay.hasActiveTextSelection { overlay.resetSelection() } }
    func clear() {
        generation += 1; task?.cancel(); task = nil
        resetSelection(); overlay.analysis = nil
    }
    func read(_ url: URL) {
        clear()
        guard ImageAnalyzer.isSupported else { return }
        let token = generation
        task = Task { [weak self] in
            // Decoding applies the photo's orientation, as the display does.
            let decoding = Task.detached(priority: .userInitiated) { try ImageMarkupRenderer.sourceImage(url) }
            guard let image = try? await decoding.value, let self, token == generation else { return }
            let result = try? await analyzer.analyze(image, orientation: .up, configuration: .init(.text))
            guard token == generation, let result, result.hasResults(for: .text) else { return }
            overlay.analysis = result
        }
    }
}
