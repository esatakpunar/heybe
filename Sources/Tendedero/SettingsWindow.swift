import AppKit
import ApplicationServices
import ServiceManagement
import SwiftUI

enum AppIdentity {
    static var name: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
        ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Heybe" }
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development" }
    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—" }
    /// A template image, so the menu bar and the accent color tint it.
    static func icon(_ shape: CGPath = HeybeIcon.filled, side: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.scaleBy(x: side / 100, y: side / 100)
            context.addPath(shape); context.fillPath()
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// Every control uses the same operation as the original menu. Reading or
/// opening settings never writes preferences or starts capture.
@MainActor
final class SettingsModel: ObservableObject {
    let line: Line
    let allowsSystemChanges: Bool
    let updates: AppUpdateController
    let capture: CaptureControl
    // Kept here rather than in the view: the view is rebuilt each time the
    // window opens, and would replay a stored request or forget a choice.
    @Published var updatesRequest = 0 { didSet { section = .updates } }
    @Published var historyCleanupKind: LibraryKind?
    @Published var section: SettingsSection = .general
    @Published var shortcutWarning: String?
    var onCommands: () -> Void = {}
    var setImages: (Bool) -> Void = { _ in }
    var setTexts: (Bool) -> Void = { _ in }
    var setLinks: (Bool) -> Void = { _ in }
    var setMetadata: (Bool) -> Void = { _ in }
    var setLibraryShortcut: (KeyShortcut?) -> Void = { _ in }
    var recordLibraryShortcut: () -> Void = {}
    var setCaptureShortcut: (KeyShortcut?, CaptureShortcut) -> Void = { _, _ in }
    var recordCaptureShortcut: (CaptureShortcut) -> Void = { _ in }
    var requestPastePermission: () -> Void = {}
    var showPermissions: () -> Void = {}
    var recordContextShortcut: (KeyboardAction) -> Void = { _ in }
    var openLibrary: () -> Void = {}
    var setScreenshots: (Bool) -> Void = { _ in }
    var addFolder: () -> Void = {}
    var addExcludedApps: () -> Void = {}
    var hasProtectedItems: () -> Bool = { false }
    var newRecoveryCode: () -> Void = {}
    var restoreProtected: () -> Void = {}
    var removeFolder: (URL) -> Void = { _ in }
    var changeToggleShortcut: () -> Void = {}
    var setCopyShortcut: (KeyShortcut?) -> Void = { _ in }
    var recordCopyShortcut: () -> Void = {}
    var changeLogin: () -> Void = {}
    var clearHistory: (LibraryKind?) -> Void = { _ in }
    var reopenForLanguage: () -> Void = {}
    let languageDefaults: UserDefaults
    private let launchLanguage: String
    private let pastePermissionGranted: () -> Bool

    init(line: Line, allowsSystemChanges: Bool = true, languageDefaults: UserDefaults = .standard, updates: AppUpdateController? = nil, capture: CaptureControl? = nil,
         pastePermissionGranted: @escaping () -> Bool = { AXIsProcessTrusted() }) {
        self.line = line; self.allowsSystemChanges = allowsSystemChanges
        self.updates = updates ?? AppUpdateController(enabled: allowsSystemChanges)
        self.capture = capture ?? CaptureControl()
        self.languageDefaults = languageDefaults; launchLanguage = LanguagePreferences.selection(languageDefaults)
        self.pastePermissionGranted = pastePermissionGranted
    }
    var language: String { LanguagePreferences.selection(languageDefaults) }
    var languageNeedsRestart: Bool { language != launchLanguage }
    // Re-read on the existing presentation/activation refresh rather than
    // retaining a warning after the user grants access in System Settings.
    private(set) var needsPastePermission = false
    // Both are system queries. The view renders on every history change, so it
    // reads these cached values instead of asking the system each time.
    private(set) var opensAtLogin = false

    func refresh() {
        needsPastePermission = !pastePermissionGranted()
        opensAtLogin = SMAppService.mainApp.status == .enabled
        objectWillChange.send()
    }
    func binding<Value>(get: @escaping () -> Value, set: @escaping (Value) -> Void) -> Binding<Value> {
        Binding(get: { get() }, set: { [weak self] value in set(value); self?.refresh() })
    }
    var copyShortcutChoice: Int {
        guard let value = line.copyLatestShortcut else { return -1 }
        return KeyShortcut.presets.firstIndex(of: value) ?? -2
    }
}

final class SettingsNativeWindow: NSWindow {
    var onCommandKey: ((NSEvent) -> Bool)?
    var onBeforeMouseKeyFocus: (() -> Void)?
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if onCommandKey?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
    override func sendEvent(_ event: NSEvent) {
        Self.prepareForMouseKeyFocus(event, isKeyWindow: isKeyWindow, onEntry: onBeforeMouseKeyFocus)
        super.sendEvent(event)
    }
    static func prepareForMouseKeyFocus(_ event: NSEvent, isKeyWindow: Bool, onEntry: (() -> Void)?) {
        guard event.type == .leftMouseDown, !isKeyWindow else { return }
        onEntry?()
    }
}

@MainActor
final class SettingsWindowController: NSWindowController {
    let model: SettingsModel
    var onBeforeMouseKeyFocus: (() -> Void)?
    init(model: SettingsModel) {
        self.model = model
        let window = SettingsNativeWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 610),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "\(AppIdentity.name) — \(L("Settings"))"
        window.minSize = NSSize(width: 690, height: 540)
        window.isReleasedWhenClosed = false
        window.onCommandKey = { [weak model] event in
            guard let model, !event.modifierFlags.intersection([.command, .control]).isEmpty,
                  model.line.keyboardBindings.action(for: event, in: .library) == .commandPalette else { return false }
            model.onCommands(); return true
        }
        window.contentView = NSHostingView(rootView: SettingsView(model: model, line: model.line))
        window.center()
        super.init(window: window)
        window.onBeforeMouseKeyFocus = { [weak self] in self?.onBeforeMouseKeyFocus?() }
        NotificationCenter.default.addObserver(self, selector: #selector(windowWillClose(_:)), name: NSWindow.willCloseNotification, object: window)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    /// The window outlives closing, but its view does not: a kept view would
    /// re-render on every history change while nobody can see it.
    @objc private func windowWillClose(_ notification: Notification) { window?.contentView = NSView() }
    func present() {
        if let window, !(window.contentView is NSHostingView<SettingsView>) {
            window.contentView = NSHostingView(rootView: SettingsView(model: model, line: model.line))
        }
        model.refresh()
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil); window?.makeKeyAndOrderFront(nil)
        if model.section == .updates { model.updates.refresh() }
    }
}

enum SettingsSection: String, CaseIterable, Identifiable {
    case general, history, sources, shortcuts, updates, about
    var id: Self { self }
    var title: String {
        switch self {
        case .general: L("General")
        case .history: L("History")
        case .sources: L("Sources")
        case .shortcuts: L("Keyboard shortcuts")
        case .updates: L("Updates")
        case .about: L("About")
        }
    }
    var icon: String {
        switch self {
        case .general: "slider.horizontal.3"
        case .history: "clock.arrow.circlepath"
        case .sources: "tray.and.arrow.down"
        case .shortcuts: "keyboard"
        case .updates: "arrow.triangle.2.circlepath"
        case .about: "info.circle"
        }
    }
}

@MainActor
private struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var line: Line

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Image(nsImage: AppIdentity.icon(side: 40)).foregroundStyle(.tint).accessibilityLabel(AppIdentity.name)
                    Text(AppIdentity.name).font(.headline)
                    Text(AppIdentity.version).font(.caption).foregroundStyle(.secondary)
                }.padding(.horizontal, 12).padding(.top, 22)
                VStack(spacing: 4) {
                    ForEach(SettingsSection.allCases) { item in
                        Button { model.section = item } label: {
                            Label(item.title, systemImage: item.icon).frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10).padding(.vertical, 9)
                                .background(model.section == item ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                                .foregroundStyle(model.section == item ? Color.white : Color.primary)
                        }.buttonStyle(.plain).accessibilityAddTraits(model.section == item ? .isSelected : [])
                    }
                }
                Spacer()
            }.padding(.horizontal, 10).frame(width: 190).background(.bar)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(model.section.title).font(.title2.bold())
                    Spacer()
                    Button(action: model.onCommands) { Label(L("Actions"), systemImage: "command") }
                        .help(L("Actions") + " · " + line.keyboardBindings.title(.commandPalette))
                        .accessibilityIdentifier("settings-actions")
                }.padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 8)
                Form {
                    switch model.section {
                    case .general: general
                    case .history: history
                    case .sources: sources
                    case .shortcuts: shortcuts
                    case .updates: AppUpdatesView(updates: model.updates)
                    case .about: about
                    }
                }.formStyle(.grouped)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.refresh() }
    }

    private var general: some View {
        Group {
            Section {
                Picker(L("Language"), selection: model.binding(get: { model.language }, set: { _ = LanguagePreferences.set($0, defaults: model.languageDefaults) })) {
                    Text(L("System default")).tag("")
                    ForEach(LanguagePreferences.available, id: \.self) { Text(LanguagePreferences.name($0)).tag($0) }
                }
                if model.languageNeedsRestart {
                    Button(L("Reopen to apply language"), action: model.reopenForLanguage)
                    Text(L("Open edits are saved before the app reopens.")).font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                Button(L("Open library"), action: model.openLibrary).disabled(line.library == nil)
                Text(L("Favorites, folders and tags keep items permanently. Other copies follow your history setting.")).font(.caption).foregroundStyle(.secondary)
            } header: { Text(L("Library")) }
            Section {
                Toggle(L("Open at login"), isOn: model.binding(get: { model.opensAtLogin }, set: { _ in model.changeLogin() }))
                    .disabled(!model.allowsSystemChanges)
            }
            Section {
                LabeledContent(L("Permissions")) { Button(L("Show…"), action: model.showPermissions) }
            }
        }
    }

    private var coach: ShortcutCoach { .init(defaults: line.library?.defaults ?? .standard) }
    private var screenshotCard: ScreenshotCardSettings { .init(defaults: line.library?.defaults ?? .standard) }
    private var sources: some View {
        Group {
            Section {
                Toggle(L("Save copied images"), isOn: model.binding(get: { ClipboardWatcher.isEnabled }, set: model.setImages))
                Toggle(L("Save copied text"), isOn: model.binding(get: { TextClipboardWatcher.isEnabled }, set: model.setTexts))
                Toggle(L("Capture copied links"), isOn: model.binding(get: { LinkHistory.isEnabled }, set: model.setLinks))
            } header: { Text(L("Clipboard")) } footer: {
                Text(L("Copies are saved locally. Text and link capture is silent. A single web address goes to Links; paragraphs stay as text."))
            }
            CaptureControlSections(capture: model.capture, addApps: model.addExcludedApps)
            Section {
                Toggle(L("Fetch link titles and thumbnails"), isOn: model.binding(get: { LinkMetadataService.isEnabled }, set: model.setMetadata))
            } header: { Text(L("Link previews")) } footer: {
                Text(L("Contacts the linked website or YouTube in the background. Private markers, local addresses and links with known secret parameters are skipped."))
            }
            Section {
                Toggle(L("Handle screenshots"), isOn: model.binding(get: { Inbox.isEnabled }, set: model.setScreenshots))
                    .disabled(!model.allowsSystemChanges)
                Toggle(L("Show a preview card"), isOn: model.binding(get: { screenshotCard.showsCard }, set: { screenshotCard.showsCard = $0 }))
                Toggle(L("Copy automatically"), isOn: model.binding(get: { screenshotCard.copiesAutomatically }, set: { screenshotCard.copiesAutomatically = $0 }))
            } header: { Text(L("Screenshots")) } footer: {
                Text(L("Screenshots go straight to the history and skip the Desktop. Your macOS screenshot settings are restored when the app quits.")
                    + "\n" + L("Copying automatically replaces what is on the clipboard. It also applies to Heybe’s own screenshots, GIFs and videos, but not to ⇧⌘5 recordings."))
            }
            Section {
                ForEach(AppDelegate.extraFolders, id: \.path) { folder in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(FileManager.default.displayName(atPath: folder.path))
                            Text(folder.path).font(.caption).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
                        }
                        Spacer()
                        Button { NSWorkspace.shared.open(folder) } label: { Image(systemName: "folder") }.accessibilityLabel(L("Open folder"))
                        Button { model.removeFolder(folder); model.refresh() } label: { Image(systemName: "minus.circle") }.accessibilityLabel(L("Stop Watching"))
                    }
                }
                Button(L("Add Folder…")) { model.addFolder(); model.refresh() }
                    .disabled(AppDelegate.extraFolders.count >= AppDelegate.maxExtraFolders || !model.allowsSystemChanges)
            } header: { Text(L("Also watch folders")) } footer: {
                Text(L("Watch up to three folders for new images. Removing a folder leaves its files untouched."))
            }
        }
    }

    private var history: some View {
        let cleanupCount = try? line.library?.unsavedHistoryCount(kind: model.historyCleanupKind)
        return Group { Section {
            ForEach(LibraryKind.allCases, id: \.self) { kind in
                Picker(kind == .image ? L("Images") : kind == .text ? L("Texts") : L("Links"), selection: model.binding(get: { line.retentionDays(for: kind) }, set: { line.setRetentionDays($0, for: kind) })) {
                    ForEach(ImageHistory.dayChoices, id: \.self) { Text(String(format: L("Keep for %d days"), $0)).tag($0) }
                }
            }
            Picker(L("Copies to clear"), selection: $model.historyCleanupKind) {
                Text(L("All types")).tag(nil as LibraryKind?)
                Text(L("Images")).tag(LibraryKind.image as LibraryKind?)
                Text(L("Texts")).tag(LibraryKind.text as LibraryKind?)
                Text(L("Links")).tag(LibraryKind.link as LibraryKind?)
            }
            if let count = cleanupCount {
                Text(String(format: L("%d unsaved copies"), count)).font(.caption).foregroundStyle(.secondary)
            }
            Button(L("Clear unsaved copies…")) { model.clearHistory(model.historyCleanupKind) }
                .disabled(line.library == nil || cleanupCount == 0)
        } header: { Text(L("History")) } footer: {
            Text(L("Unsaved copies expire to recoverable Trash. Saved items and original files are kept."))
        }
        if model.hasProtectedItems() {
            Section {
                Button(L("Make a new recovery code…"), action: model.newRecoveryCode)
                Button(L("Enter recovery code…"), action: model.restoreProtected)
            } header: { Text(L("Protected items")) } footer: {
                Text(L("The recovery code opens protected items after you move to a new Mac or erase this one. Heybe cannot show the old code again."))
            }
        } }
    }

    private var shortcuts: some View {
        Group {
            if let warning = model.shortcutWarning {
                Section {
                    Label { Text(warning) } icon: { Image(systemName: "exclamationmark.triangle") }
                        .foregroundStyle(.orange).accessibilityIdentifier("shortcut-recording-warning")
                }
            }
            Section(L("Paste into previous app")) {
                if model.needsPastePermission {
                    Text(L("Accessibility permission is needed to paste into another app.")).font(.caption).foregroundStyle(.secondary)
                }
                if #available(macOS 27, *) {
                    Button(L("Open Device Control and Data Access"), action: model.requestPastePermission)
                } else {
                    Button(L("Open Accessibility Settings"), action: model.requestPastePermission)
                }
            }
            Section(L("Show or hide the panel")) {
                LabeledContent(L("Shortcut")) { Text(Shortcut.current?.display ?? L("None")).monospaced() }
                Button(L("Change Shortcut…"), action: model.changeToggleShortcut)
            }
            Section {
                Toggle(L("Teach shortcuts"), isOn: model.binding(get: { coach.isEnabled }, set: { coach.isEnabled = $0 }))
            } footer: {
                Text(L("After you use the mouse or the Actions list, the panel names the key for it. Holding ⌘ shows the keys. Only how often you used each key is stored, on this Mac.")).font(.caption).foregroundStyle(.secondary)
            }
            Section(L("Copy latest image")) {
                Picker(L("Copy-latest shortcut"), selection: model.binding(get: { model.copyShortcutChoice }, set: {
                    if $0 == -1 { model.setCopyShortcut(nil) }
                    else if KeyShortcut.presets.indices.contains($0) { model.setCopyShortcut(KeyShortcut.presets[$0]) }
                })) {
                    Text(L("Off")).tag(-1)
                    ForEach(KeyShortcut.presets.indices, id: \.self) { Text(KeyShortcut.presets[$0].title).tag($0) }
                    if let custom = line.copyLatestShortcut, model.copyShortcutChoice == -2 { Text(custom.title).tag(-2) }
                }
                Button(L("Record shortcut…"), action: model.recordCopyShortcut)
            }
            Section(L("Screenshot of window or area")) {
                captureShortcutRow(.screenshot)
                Text(L("Takes a picture of one window, without the windows in front of it, or of a part of the screen.")).font(.caption).foregroundStyle(.secondary)
            }
            Section(L("Record GIF of window or area")) {
                captureShortcutRow(.gif)
            }
            Section(L("Record video of window or area")) {
                captureShortcutRow(.video)
                Text(L("Both record one window or a part of the screen without sound. Press the shortcut again to stop: the GIF or video is copied, ready to paste.")).font(.caption).foregroundStyle(.secondary)
            }
            Section(L("Browsing shortcuts")) {
                Text(L("Single keys work while browsing Library or a preview. The panel’s own keys are fixed. Typing and standard editing shortcuts stay with the editor.")).font(.caption).foregroundStyle(.secondary)
                ForEach(KeyboardAction.remappable.filter { $0.settingsGroup == 0 }) { shortcutRow($0) }
                DisclosureGroup(L("Navigation and selection")) {
                    ForEach(KeyboardAction.remappable.filter { $0.settingsGroup == 1 }) { shortcutRow($0) }
                }
                DisclosureGroup(L("Library actions")) {
                    ForEach(KeyboardAction.remappable.filter { $0.settingsGroup == 2 }) { shortcutRow($0) }
                }
                Button(L("Reset all browsing shortcuts")) { do { try line.keyboardBindings.reset(); line.notice = nil } catch { line.notice = error.localizedDescription }; model.refresh() }
                if let notice = line.notice { Text(notice).font(.caption).foregroundStyle(.secondary) }
            }
            Section(L("Open library")) {
                LabeledContent(L("Shortcut")) { Text(line.libraryShortcut?.title ?? L("Off")).monospaced() }
                HStack {
                    Button(L("Use ⌃⌥L")) { model.setLibraryShortcut(KeyShortcut(keyCode: 37, modifiers: 4096 | 2048, keyLabel: "L")); model.refresh() }
                    Button(L("Record shortcut…"), action: model.recordLibraryShortcut)
                    Button(L("Off")) { model.setLibraryShortcut(nil); model.refresh() }
                }
                Text(L("This shortcut opens Library from other apps. In the panel, press ⌘L.")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func captureShortcutRow(_ kind: CaptureShortcut) -> some View {
        LabeledContent(L("Shortcut")) { Text(line.captureShortcut(kind)?.title ?? L("Off")).monospaced() }
        HStack {
            Button(L("Reset to default")) { model.setCaptureShortcut(kind.standard, kind); model.refresh() }
            Button(L("Record shortcut…")) { model.recordCaptureShortcut(kind) }
            Button(L("Off")) { model.setCaptureShortcut(nil, kind); model.refresh() }
        }
    }
    private func shortcutRow(_ action: KeyboardAction) -> some View {
        LabeledContent {
            HStack {
                Button(line.keyboardBindings.title(action).isEmpty ? L("Off") : line.keyboardBindings.title(action)) { model.recordContextShortcut(action) }
                    .monospaced().accessibilityLabel(action.title).help(L("Record shortcut…"))
                Menu {
                    Button(L("Off")) { do { try line.keyboardBindings.set([], for: action) } catch { line.notice = error.localizedDescription }; model.refresh() }
                    Button(L("Reset to default")) { do { try line.keyboardBindings.reset(action); line.notice = nil } catch { line.notice = error.localizedDescription }; model.refresh() }
                } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.borderlessButton).fixedSize().accessibilityLabel(action.title + " · " + L("Settings"))
            }
        } label: {
            VStack(alignment: .leading, spacing: 3) { Text(action.title); Text(action.scopeTitle).font(.caption).foregroundStyle(.secondary) }
        }.accessibilityElement(children: .contain)
    }

    private var about: some View {
        Group {
            Section {
                LabeledContent(L("Application"), value: AppIdentity.name)
                LabeledContent(L("Version"), value: "\(AppIdentity.version) (\(AppIdentity.build))")
                Text(L("Image, text and link history, with a private local library."))
                    .foregroundStyle(.secondary)
            }
            if model.updates.isConfigured {
                Section {
                    Button(L("Check for updates…")) { model.section = .updates; model.updates.manualCheck() }
                }
            }
            Section {
                Button(L("See releases on GitHub…")) { NSWorkspace.shared.open(AppDelegate.updatesURL) }
            }
        }
    }
}

@MainActor
private struct CaptureControlSections: View {
    @ObservedObject var capture: CaptureControl
    let addApps: () -> Void
    var body: some View {
        Section {
            HStack {
                if let paused = capture.pauseDescription { Label(paused, systemImage: "pause.circle") }
                Spacer()
                Button(capture.pausedUntil == nil ? L("Pause clipboard for 1 hour") : L("Resume clipboard"), action: capture.togglePause)
            }
        } footer: {
            Text(L("Nothing you copy during a pause is saved, not even later. Screenshots saved as files are still added."))
        }
        Section {
            ForEach(capture.excludedApps, id: \.self) { app in
                let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app)
                HStack {
                    if let url { Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 24, height: 24).accessibilityHidden(true) }
                    Text(url.map { FileManager.default.displayName(atPath: $0.path) } ?? app)
                    Spacer()
                    Button { capture.include(app) } label: { Image(systemName: "minus.circle") }.accessibilityLabel(L("Remove from list"))
                }
            }
            Button(L("Add App…"), action: addApps)
        } header: { Text(L("Excluded apps")) } footer: {
            Text(L("Copies made while one of these apps is in front are not saved."))
        }
    }
}

@MainActor
private struct AppUpdatesView: View {
    @ObservedObject var updates: AppUpdateController
    var body: some View {
        if updates.isConfigured { channel } else {
            Section(L("App updates")) {
                Text(L("This copy was built from source and does not update itself.")).foregroundStyle(.secondary)
                Button(L("See releases on GitHub…")) { NSWorkspace.shared.open(updates.releaseNotesURL) }
            }
        }
    }
    @ViewBuilder private var channel: some View {
        Section {
            HStack(spacing: 16) {
                Image(nsImage: AppIdentity.icon(side: 44)).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 5) {
                    Text(AppIdentity.name).font(.title3.bold())
                    Text("\(AppIdentity.version) · \(AppIdentity.build)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if updates.availableVersion != nil {
                    Label(L("Update available"), systemImage: "arrow.down.circle.fill")
                        .font(.caption.weight(.medium)).foregroundStyle(.tint)
                }
            }.padding(.vertical, 8)
        }
        Section(L("App updates")) {
            Toggle(L("Automatically check for updates"), isOn: Binding(
                get: { updates.automaticChecksEnabled },
                set: { updates.setAutomaticChecksEnabled($0) }
            ))
            Text(L("Checks at launch and every hour. You choose when to download and install."))
                .font(.caption).foregroundStyle(.secondary)
            Text(L("New versions also appear in the menu bar. macOS may ask to allow notifications."))
                .font(.caption).foregroundStyle(.secondary)
            Text(updates.status).textSelection(.enabled)
            if let date = updates.lastSuccessfulCheck {
                LabeledContent(L("Last checked"), value: date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let error = updates.error {
                Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled)
            }
            if updates.busy { ProgressView().controlSize(.small) }
            HStack {
                Button(updates.availableVersion == nil ? L("Check for updates…") : L("Update…")) {
                    if let build = updates.availableBuild { updates.installAvailableUpdate(expectedBuild: build) }
                    else { updates.manualCheck() }
                }
                .buttonStyle(.borderedProminent)
                Link(L("Release notes"), destination: updates.releaseNotesURL)
            }.disabled(updates.busy)
            Text(L("Updates are downloaded only when you choose Install. Your history and settings stay on this Mac."))
                .font(.caption).foregroundStyle(.secondary)
        }.onAppear { updates.refresh() }
        Section {
            Label(L("Signed updates · No account or token needed"), systemImage: "checkmark.shield")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
