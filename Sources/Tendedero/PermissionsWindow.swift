import AppKit
import SwiftUI

/// The two macOS permissions Heybe can use. Both are optional.
enum AppPermission: CaseIterable, Identifiable {
    case accessibility, screenRecording
    var id: Self { self }
    var title: String {
        switch self { case .accessibility: L("Paste into other apps"); case .screenRecording: L("Screenshots, GIFs and videos") }
    }
    var reason: String {
        switch self {
        case .accessibility: L("Lets ⌘Return paste an item straight into the app you came from.")
        case .screenRecording: L("Lets Heybe capture the window or area you choose, and only when you press the shortcut.")
        }
    }
    var symbol: String { switch self { case .accessibility: "doc.on.clipboard"; case .screenRecording: "camera.viewfinder" } }
    var isGranted: Bool { switch self { case .accessibility: AXIsProcessTrusted(); case .screenRecording: CGPreflightScreenCaptureAccess() } }
}

@MainActor final class PermissionsModel: ObservableObject {
    @Published private(set) var granted = Set<AppPermission>()
    @Published private(set) var asked = Set<AppPermission>()
    private let isGranted: (AppPermission) -> Bool
    private let request: (AppPermission) -> Void
    var onReopen: () -> Void = {}, onDone: () -> Void = {}

    init(isGranted: @escaping (AppPermission) -> Bool = { $0.isGranted }, request: @escaping (AppPermission) -> Void) {
        self.isGranted = isGranted; self.request = request; refresh()
    }
    var isMissingAny: Bool { granted.count < AppPermission.allCases.count }
    /// macOS tells a running app about Screen Recording only after it was reopened.
    var mayNeedReopening: Bool { asked.contains(.screenRecording) && !granted.contains(.screenRecording) }
    /// macOS keeps showing the switch of a copy with an older signature, though it no longer counts.
    var mayHaveOldEntry: Bool { !asked.subtracting(granted).isEmpty }
    func refresh() {
        let now = Set(AppPermission.allCases.filter(isGranted))
        if now != granted { granted = now }
    }
    func allow(_ permission: AppPermission) { asked.insert(permission); request(permission); refresh() }
}

struct PermissionsView: View {
    @ObservedObject var model: PermissionsModel
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(L("Allow what you want to use")).font(.title2.bold())
            Text(L("Copying, searching and the Library work without these. You can change your mind later in Settings.")).foregroundStyle(.secondary)
            ForEach(AppPermission.allCases) { permission in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: permission.symbol).font(.title2).frame(width: 30).foregroundStyle(.tint).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(permission.title).font(.headline)
                        Text(permission.reason).font(.callout).foregroundStyle(.secondary)
                    }.accessibilityElement(children: .combine)
                    Spacer(minLength: 12)
                    if model.granted.contains(permission) {
                        Label(L("Allowed"), systemImage: "checkmark.circle.fill").foregroundStyle(.green).fixedSize()
                    } else {
                        Button(L("Allow…")) { model.allow(permission) }.fixedSize().accessibilityLabel(L("Allow…") + " " + permission.title)
                    }
                }
            }
            if model.mayHaveOldEntry {
                Text(L("Is Heybe already on in the list? Select it, remove it with −, then choose Allow… again.")).font(.callout).foregroundStyle(.secondary)
            }
            if model.mayNeedReopening {
                HStack {
                    Text(L("Turned on Screen Recording? It works after Heybe is reopened.")).font(.callout)
                    Spacer(minLength: 12)
                    Button(L("Reopen Heybe"), action: model.onReopen).fixedSize()
                }.padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            }
            HStack { Spacer(); Button(L("Done"), action: model.onDone).keyboardShortcut(.defaultAction) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(24).frame(width: 500)
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in model.refresh() }
    }
}

@MainActor final class PermissionsWindow: NSObject, NSWindowDelegate {
    // 0.10.0 changed the signature, and macOS then forgets permissions: offer them once more.
    private static let offeredKey = "permissionsOfferedForDeveloperID"
    let window: NSWindow
    var onClose: () -> Void = {}

    init(model: PermissionsModel) {
        let host = NSHostingController(rootView: PermissionsView(model: model)); host.sizingOptions = .preferredContentSize
        window = NSWindow(contentViewController: host)
        super.init()
        window.styleMask = [.titled, .closable]; window.title = AppIdentity.name
        window.isReleasedWhenClosed = false; window.delegate = self
        model.onDone = { [weak self] in self?.window.close() }
    }
    /// Once per Mac, and only when something is missing.
    static func shouldOffer(_ model: PermissionsModel, defaults: UserDefaults) -> Bool {
        guard model.isMissingAny, !defaults.bool(forKey: offeredKey) else { return false }
        defaults.set(true, forKey: offeredKey); return true
    }
    func show() { NSApp.activate(ignoringOtherApps: true); window.center(); window.makeKeyAndOrderFront(nil) }
    func windowWillClose(_ notification: Notification) { onClose() }
}
