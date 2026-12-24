import AppKit
import SwiftUI

/// Which copies are collected, and how an empty panel can turn that on.
struct QuickPanelCapture {
    var isOn: (LibraryKind) -> Bool = { _ in true }
    var turnOn: (LibraryKind) -> Void = { _ in }
}

struct QuickPanelView: View {
    static let rowHeight: CGFloat = 44
    @ObservedObject var model: QuickPanelModel
    let searchField: NSTextField
    let capture: QuickPanelCapture
    let send: (QuickPanelCommand) -> Void
    @State private var captureChanges = 0

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if model.showsShortcuts { QuickPanelShortcutList(coach: model.coach) } else if model.rows.isEmpty { placeholder } else { list }
            Divider()
            footer
        }
        .overlay(RoundedRectangle(cornerRadius: QuickPanelWindow.cornerRadius, style: .circular)
            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1).allowsHitTesting(false))
        .ignoresSafeArea()
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 15)).foregroundStyle(.secondary).accessibilityHidden(true)
            QuickPanelSearchField(field: searchField).frame(height: 24)
            if model.pinnedOnly {
                Button { send(.pinnedOnly) } label: { Image(systemName: "pin.fill").foregroundStyle(.tint) }
                    .buttonStyle(.plain).help(L("Favorites") + " ⇧⌘F").accessibilityLabel(L("Favorites"))
            }
            HStack(spacing: 2) {
                ForEach(QuickPanelModel.kinds, id: \.self) { kind in
                    let active = model.kind == kind
                    Button { choose(kind) } label: {
                        Text(Self.title(kind)).font(.system(size: 12, weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? .primary : .secondary)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Color.primary.opacity(active ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
                }
            }.fixedSize()
        }.padding(.horizontal, 16).frame(height: 52)
    }
    private func choose(_ kind: LibraryKind?) {
        guard let from = QuickPanelModel.kinds.firstIndex(of: model.kind), let to = QuickPanelModel.kinds.firstIndex(of: kind), from != to else { return }
        send(.filter(to - from))
    }
    static func title(_ kind: LibraryKind?) -> String {
        switch kind { case nil: L("All"); case .image: L("Images"); case .text: L("Texts"); case .link: L("Links") }
    }

    private var list: some View {
        ScrollViewReader { scroll in
            ScrollView {
                TimelineView(.periodic(from: .now, by: 30)) { time in
                    LazyVStack(spacing: 0) {
                        ForEach(model.rows) { record in
                            QuickPanelRow(record: record, now: time.date, selected: model.selectedIDs.contains(record.id),
                                          slot: model.visibleSlot(of: record.id), model: model, send: send)
                                .frame(height: Self.rowHeight).id(record.id)
                                .onAppear { model.rowBecameVisible(record.id) }
                        }
                    }.padding(.horizontal, 8)
                }.background(QuickPanelScrollProbe(model: model))
            }
            .contentMargins(.vertical, 6, for: .scrollContent)
            .onChange(of: model.focusedID) { _, id in if let id { scroll.scrollTo(id) } }
            // The first row can be selected already while the list is scrolled away from it.
            .onChange(of: model.returnsToTop) { if let id = model.rows.first?.id { scroll.scrollTo(id, anchor: .top) } }
        }
    }

    private var placeholder: some View {
        VStack(spacing: 12) {
            if model.isLoading {
                EmptyView()
            } else if !model.query.isEmpty || model.kind != nil || model.pinnedOnly {
                Text(L("No matching items")).foregroundStyle(.secondary)
            } else {
                Text(L("Nothing copied yet")).foregroundStyle(.secondary)
                HStack {
                    if !capture.isOn(.text) { Button(L("Collect text")) { capture.turnOn(.text); captureChanges += 1 } }
                    if !capture.isOn(.image) { Button(L("Collect images")) { capture.turnOn(.image); captureChanges += 1 } }
                }.id(captureChanges)
            }
        }.font(.system(size: 13)).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            if let notice = model.notice {
                Text(notice).lineLimit(1).truncationMode(.tail).foregroundStyle(.primary).help(notice)
                Spacer()
                if let tip = model.tip { tipText(tip) }
            } else if model.showsShortcuts {
                Text(String(format: L("%1$d of %2$d learned. A key counts after three uses."), learned, shortcuts.count)).monospacedDigit().lineLimit(1)
                Spacer()
                Button { send(.cancel) } label: { hint("Esc", L("Close")) }.buttonStyle(.plain)
            } else if model.showsKeys {
                ViewThatFits(in: .horizontal) {
                    keys([.paste, .edit, .pin, .remove, .library, .actions]); keys([.paste, .edit, .pin, .library, .actions]); keys([.paste, .edit, .pin, .actions])
                }
                Spacer(minLength: 0)
            } else if let tip = model.tip {
                tipText(tip)
                Spacer()
                Button { send(.actions) } label: { hint("⌘K", L("Actions")) }.buttonStyle(.plain)
            } else {
                hint("↵", L("Copy")); hint("⌘↵", L("Paste")); hint("Space", L("Preview"))
                if let row = model.editableRow {
                    Button { send(.edit) } label: { hint("⌘E", row.kind == .image ? L("Edit image") : L("Edit text")) }.buttonStyle(.plain)
                }
                Spacer()
                if model.actionIDs.count > 1 { Text(String(format: L("%d selected"), model.actionIDs.count)).monospacedDigit() }
                Button { send(.actions) } label: { hint("⌘K", L("Actions")) }.buttonStyle(.plain)
            }
        }.font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 16).frame(height: 32)
    }
    private var shortcuts: [TaughtShortcut] { TaughtShortcut.allCases.filter { $0.key != nil } }
    private var learned: Int { shortcuts.filter(model.coach.isLearned).count }
    private func keys(_ shortcuts: [TaughtShortcut]) -> some View {
        HStack(spacing: 14) { ForEach(shortcuts, id: \.self) { hint($0.key ?? "", $0.title) } }
    }
    private func tipText(_ tip: TaughtShortcut) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "keyboard").accessibilityHidden(true)
            Text(L("Next time:"))
            Text(tip.key ?? "").fontWeight(.semibold)
            Text(tip.title)
        }.foregroundStyle(.tint).lineLimit(1).fixedSize().accessibilityElement(children: .combine)
    }
    private func hint(_ key: String, _ title: String) -> some View {
        HStack(spacing: 4) { Text(key).fontWeight(.semibold); Text(title) }.fixedSize().contentShape(Rectangle())
    }
}

/// Every key of the panel on one page, with a check mark on the ones in use.
struct QuickPanelShortcutList: View {
    let coach: ShortcutCoach
    var body: some View {
        let shortcuts = TaughtShortcut.allCases.filter { $0.key != nil }, half = (shortcuts.count + 1) / 2
        HStack(alignment: .top, spacing: 24) {
            column(shortcuts.prefix(half)); column(shortcuts.dropFirst(half))
        }.padding(.horizontal, 20).padding(.vertical, 16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
    private func column(_ shortcuts: ArraySlice<TaughtShortcut>) -> some View {
        VStack(spacing: 0) {
            ForEach(shortcuts, id: \.self) { shortcut in
                let learned = coach.isLearned(shortcut)
                HStack(spacing: 8) {
                    Text(shortcut.key ?? "").font(.system(size: 12, weight: .semibold)).frame(width: 58, alignment: .trailing)
                    Text(shortcut.title).font(.system(size: 12)).lineLimit(1).truncationMode(.tail).help(shortcut.title)
                    Spacer(minLength: 4)
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.tint)
                        .opacity(learned ? 1 : 0).accessibilityLabel(L("Learned")).accessibilityHidden(!learned)
                }.frame(height: 34).accessibilityElement(children: .combine)
            }
        }.frame(maxWidth: .infinity)
    }
}

/// Sits behind the rows and answers which one is at the top of the scroll view.
private struct QuickPanelScrollProbe: NSViewRepresentable {
    let model: QuickPanelModel
    func makeNSView(context: Context) -> NSView {
        let view = QuickPanelScrollProbeView()
        view.onScroll = { [weak model] in model?.listScrolled() }
        model.firstVisibleIndex = { [weak view] in
            guard let view, let clip = view.enclosingScrollView?.contentView else { return 0 }
            let offset = clip.bounds.minY - view.convert(view.bounds, to: clip).minY
            // A row counts as visible once most of it is.
            return max(0, Int((offset / QuickPanelView.rowHeight + 0.6).rounded(.down)))
        }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}

private final class QuickPanelScrollProbeView: NSView {
    var onScroll: (() -> Void)?
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        guard window != nil, let clip = enclosingScrollView?.contentView else { return }
        clip.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: clip)
    }
    @objc private func scrolled() { onScroll?() }
}

private struct QuickPanelSearchField: NSViewRepresentable {
    let field: NSTextField
    func makeNSView(context: Context) -> NSTextField { field }
    func updateNSView(_ view: NSTextField, context: Context) {}
}

struct QuickPanelRow: View {
    let record: LibraryRecord
    let now: Date
    let selected: Bool
    /// Which number key copies this row, while the keys are shown.
    var slot: Int?
    let model: QuickPanelModel
    let send: (QuickPanelCommand) -> Void

    var body: some View {
        HStack(spacing: 10) {
            QuickPanelThumbnail(record: record, selected: selected).frame(width: 32, height: 32)
            Text(Self.title(record)).font(.system(size: 13)).lineLimit(1).truncationMode(.tail)
            if record.isProtected { Text(verbatim: "••••••").font(.system(size: 13)).opacity(0.6).fixedSize().accessibilityHidden(true) }
            Spacer(minLength: 12)
            if record.favorite { Image(systemName: "pin.fill").font(.system(size: 10)).accessibilityLabel(L("Favorites")) }
            // The key takes the place of the date, so the title does not move.
            Text(Self.age(record.createdAt, now: now)).font(.system(size: 11)).monospacedDigit().fixedSize()
                .foregroundStyle(selected ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary))
                .opacity(slot == nil ? 1 : 0)
                .overlay(alignment: .trailing) {
                    if let slot { Text(verbatim: "⌘\(slot + 1)").font(.system(size: 12, weight: .semibold)).monospacedDigit().fixedSize() }
                }
        }
        .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .padding(.horizontal, 8).frame(maxHeight: .infinity)
        .background(selected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 8))
        .overlay(QuickPanelRowMouse(id: record.id, model: model, send: send))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.select(record.id); send(.copyAndClose) }
    }

    /// A link without a fetched title shows its address, not only its host,
    /// and a copied image never shows the identifier in its generated file name.
    static func title(_ record: LibraryRecord) -> String {
        if record.kind == .image, record.shelfName == nil, record.displayTitle.range(of: #"^Clipboard [0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}$"#, options: .regularExpression) != nil {
            return L("Image")
        }
        guard record.kind == .link, record.shelfName == nil, record.metadataTitle?.isEmpty != false,
              let address = record.originalURL else { return record.displayTitle }
        return address.replacingOccurrences(of: #"^https?://(www\.)?"#, with: "", options: .regularExpression)
    }
    private static let ages: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated; formatter.dateTimeStyle = .named
        return formatter
    }()
    static func age(_ date: Date, now: Date) -> String {
        // Under a minute reads as "now" instead of a ticking count of seconds.
        let seconds = now.timeIntervalSince(date)
        return ages.localizedString(fromTimeInterval: seconds < 60 ? 0 : -seconds)
    }
}

private struct QuickPanelThumbnail: View {
    let record: LibraryRecord
    let selected: Bool
    @State private var image: NSImage?
    private static let cache: NSCache<NSString, NSImage> = { let cache = NSCache<NSString, NSImage>(); cache.countLimit = 300; return cache }()

    private var path: String? { record.kind == .image ? record.path : record.thumbnailPath }
    private var key: String { "\(path ?? "")|\(record.updatedAt.timeIntervalSince1970)" }

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill).frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                if record.recordingLike { Image(systemName: "play.fill").font(.system(size: 10)).foregroundStyle(.white).shadow(radius: 2) }
            } else {
                Image(systemName: record.isProtected ? "lock.fill" : record.kind == .image ? "photo" : record.kind == .text ? "text.alignleft" : "link")
                    .font(.system(size: 14)).foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
            }
        }
        .accessibilityLabel(record.isProtected ? L("Protected item") : QuickPanelView.title(record.kind))
        .task(id: key) {
            guard let path else { image = nil; return }
            if let known = Self.cache.object(forKey: key as NSString) { image = known; return }
            let decoded = await Task.detached(priority: .userInitiated) { decodeThumbnail(URL(fileURLWithPath: path), maxPixels: 128) }.value
            guard !Task.isCancelled else { return }
            image = decoded.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
            if let image { Self.cache.setObject(image, forKey: key as NSString) }
        }
    }
}

private extension LibraryRecord {
    var recordingLike: Bool { kind == .image && fileURL.map(isRecordingFile) == true }
}

/// Click selects, double click copies, right click opens the actions, and a
/// drag carries the whole selection out.
private struct QuickPanelRowMouse: NSViewRepresentable {
    let id: UUID
    let model: QuickPanelModel
    let send: (QuickPanelCommand) -> Void
    func makeNSView(context: Context) -> QuickPanelRowMouseView { QuickPanelRowMouseView() }
    func updateNSView(_ view: QuickPanelRowMouseView, context: Context) { view.id = id; view.model = model; view.send = send }
}

final class QuickPanelRowMouseView: NSView, NSDraggingSource {
    var id: UUID?
    weak var model: QuickPanelModel?
    var send: ((QuickPanelCommand) -> Void)?
    private var down: NSPoint?
    /// A press inside a batch may start a drag, so it narrows the selection on release.
    private var selectsOnRelease = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func isAccessibilityElement() -> Bool { false }

    override func mouseDown(with event: NSEvent) {
        guard let id, let model else { return }
        if event.clickCount == 2 { down = nil; model.select(id); send?(.copyAndClose); return }
        down = event.locationInWindow; selectsOnRelease = false
        if event.modifierFlags.contains(.command) { model.select(id, toggle: true) }
        else if model.selectedIDs.count > 1, model.selectedIDs.contains(id) { selectsOnRelease = true }
        else { model.select(id) }
    }
    override func mouseDragged(with event: NSEvent) {
        guard let id, let model, let down, hypot(event.locationInWindow.x - down.x, event.locationInWindow.y - down.y) > 4 else { return }
        self.down = nil; selectsOnRelease = false
        let items = model.dragItems(for: id).enumerated().map { index, value -> NSDraggingItem in
            let item = NSDraggingItem(pasteboardWriter: value.writer), image = value.image ?? NSImage()
            item.setDraggingFrame(NSRect(x: 8 + CGFloat(min(index, 5)) * 4, y: 6, width: 32, height: 32), contents: image)
            return item
        }
        guard !items.isEmpty else { return }
        beginDraggingSession(with: items, event: event, source: self).draggingFormation = .stack
    }
    override func mouseUp(with event: NSEvent) {
        if selectsOnRelease, let id { model?.select(id) }
        down = nil; selectsOnRelease = false
    }
    override func rightMouseDown(with event: NSEvent) {
        guard let id, let model else { return }
        if !model.selectedIDs.contains(id) { model.select(id) }
        send?(.actions)
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
}
