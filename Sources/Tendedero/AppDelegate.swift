import AVFoundation
import AppKit
import ApplicationServices
import Carbon
import Combine
import Quartz
import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let line: Line
    private let clipboardSource: (any ClipboardSource)?
    private let watchesFiles: Bool
    private let startupError: String?
    private let isolatedCopyBoard: NSPasteboard?
    private let ownsKeyboardFocus: @MainActor () -> Bool
    private let capture: CaptureControl

    override init() {
        do { line = Line(library: try LibraryStore(defaults: .standard, inbox: Inbox.folder), pruneOnLoad: false); startupError = nil }
        catch {
            startupError = L("Library could not be opened. Existing history is kept; capture is paused.")
            line = Line(defaults: UserDefaults(suiteName: "local.clipboardline.recovery")!, inbox: Inbox.folder.appendingPathComponent("Recovery"), pruneOnLoad: false)
        }
        clipboardSource = nil; watchesFiles = true
        capture = CaptureControl()
        isolatedCopyBoard = nil
        ownsKeyboardFocus = { NSApp?.keyWindow != nil }
        directPaste = DirectPasteCoordinator()
        super.init()
    }

    init(line: Line, clipboardSource: (any ClipboardSource)? = nil, watchesFiles: Bool = true, copyPasteboard: NSPasteboard? = nil, directPaste: DirectPasteCoordinator? = nil, ownsKeyboardFocus: (@MainActor () -> Bool)? = nil, capture: CaptureControl? = nil) {
        self.line = line
        startupError = nil
        isolatedCopyBoard = copyPasteboard
        self.capture = capture ?? CaptureControl()
        self.directPaste = directPaste ?? DirectPasteCoordinator()
        self.ownsKeyboardFocus = ownsKeyboardFocus ?? { NSApp?.keyWindow != nil }
        self.clipboardSource = clipboardSource; self.watchesFiles = watchesFiles
        super.init()
    }
    private(set) lazy var panelModel: QuickPanelModel? = line.library.map { QuickPanelModel(store: $0, pasteboard: isolatedCopyBoard ?? .general) }
    private(set) var quickPanel: QuickPanelWindow?
    /// A failure reported while the panel was closed, shown at its next opening.
    private var unseenNotice: String?
    private var statusItem: NSStatusItem!
    #if STANDALONE_TESTS
    var statusToolTipForTesting: String { statusItem?.button?.toolTip ?? "" }
    var statusDimmedForTesting: Bool { statusItem?.button?.appearsDisabled ?? false }
    #endif
    private var watcher: ScreenshotWatcher!
    /// In inbox mode, a second watcher on the Desktop. If a macOS version
    /// ignores the screenshot settings (macOS 27 renamed one), captures keep
    /// landing on the Desktop, and they still reach the history.
    private var safetyWatcher: ScreenshotWatcher?
    private var folderWatchers: [ScreenshotWatcher] = []
    private lazy var clipboardWatcher: ClipboardWatcher = {
        let callback: (URL) -> Void = { [weak self] in self?.hangCapture($0) }
        let allowed: () -> Bool = { [capture] in capture.allowsCapture }
        if let clipboardSource { return ClipboardWatcher(source: clipboardSource, folder: line.historyFiles.inbox, isAllowed: allowed, onImage: callback) }
        return ClipboardWatcher(isAllowed: allowed, onImage: callback)
    }()
    private var signalSources: [DispatchSourceSignal] = []
    private var hotKey: HotKey?
    private var copyHotKey: HotKey?
    private var libraryHotKey: HotKey?
    private var captureHotKeys = [CaptureShortcut: HotKey]()
    private var screenshotPicker: RecordingPicker?
    private var permissionsWindow: PermissionsWindow?
    /// Takes the picture; tests replace it.
    var takePicture: (RecordingTarget) async throws -> (image: CGImage, scale: CGFloat) = { try await WindowScreenshot.take($0) }
    private(set) lazy var recording: RecordingSession = makeRecording()
    private var recordingClock: Timer?
    /// What the finished recording is copied as.
    private var recordingFormat = RecordingFormat.gif
    private var gifs = [UUID: Task<Int, Error>]()
    /// The video each GIF was made from in this session; trimming gives it another file.
    private var gifSources = [UUID: URL]()
    private var statusMenu: NSMenu?
    private let directPaste: DirectPasteCoordinator
    private var pasteFocusHandoffDepth = 0
    /// The image whose text is being read for a paste, until the panel opens or closes.
    private var textPasteID: UUID?
    private lazy var imageTextCopy: ImageTextCopy? = line.library.map { store in
        ImageTextCopy(store: store, writeText: { [weak self] text in
            ClipboardTransfer.write(ClipboardTransfer.textItems([text]), to: self?.isolatedCopyBoard ?? .general, recorded: true)
        })
    }
    private(set) var commandPalette: CommandPalette?
    private(set) var tagPicker: TagPicker?
    private(set) var nameAndPinPicker: NameAndPinPicker?
    private var isPasting = false
    private(set) var preview: ImagePreview?
    private(set) var textPreview: TextPreview?
    private(set) var linkPreview: LinkPreview?
    private(set) var libraryController: LibraryWindowController?
    private lazy var metadataService: LinkMetadataService? = line.library.map { LinkMetadataService(store: $0) }
    private(set) var previewSession: PanelPreviewSession?
    private(set) var pinFolderPicker: PinFolderPicker?
    private lazy var protectedItems: ProtectedItems? = line.library.map { ProtectedItems(store: $0) }
    private let protectedClipboard = ProtectedClipboard()
    private var protectedWindow: ProtectedItemWindow?
    /// One identity prompt at a time.
    private var isOpeningProtected = false
    private var panelDismissals = 0
    private var previewDisplayedID: UUID?
    private(set) var previewWindow: ActionPreviewPanel?
    private var emptyPreview: EmptyShelfPreview?
    private(set) var screenshotCard: ScreenshotCard?
    /// The screenshot being edited from its card; its saved edits are copied.
    private var editedScreenshotID: UUID?
    private lazy var textWatcher: TextClipboardWatcher = {
        let callback: (String) -> Void = { [weak self] text in
            // Capture only changes data. It never opens the panel or
            // requests keyboard focus.
            self?.receiveCopiedText(text)
        }
        let link: (URL) -> Void = { [weak self] url in if let record = self?.line.links.add(url) { self?.metadataService?.request([record.id]) } }
        let allowed: () -> Bool = { [capture] in capture.allowsCapture }
        if let clipboardSource { return TextClipboardWatcher(source: clipboardSource, onText: callback, onLink: link, capturesText: { TextClipboardWatcher.isEnabled }, capturesLinks: { LinkHistory.isEnabled }, isAllowed: allowed) }
        return TextClipboardWatcher(onText: callback, onLink: link, capturesText: { TextClipboardWatcher.isEnabled }, capturesLinks: { LinkHistory.isEnabled }, isAllowed: allowed)
    }()
    private var shortcutRecorder: ShortcutRecorder?
    private var shortcutRestoreWarning: String?
    private(set) var settingsController: SettingsWindowController?
    private lazy var appUpdates: AppUpdateController = {
        let controller = AppUpdateController(enabled: watchesFiles)
        controller.canQuit = { [weak self] in
            guard let self else { return false }
            return !self.recording.isRecording && (self.flushPreviewEdits()) && (self.libraryController?.flush() ?? true)
        }
        return controller
    }()
    private let updateNotifications = UpdateNotifications()
    private var updateWakeObserver: NSObjectProtocol?
    private var operationBusy = false
    private var previousApplication: NSRunningApplication?
    private var cancellables = Set<AnyCancellable>()
    private var historyTimer: Timer?
    private var imageSearch: LibraryImageSearch?

    /// Whether the panel is open.
    private(set) var isRevealed = false

    @discardableResult
    func installQuickPanel(reduceMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }) -> QuickPanelWindow? {
        guard quickPanel == nil, let model = panelModel else { return quickPanel }
        let capture = QuickPanelCapture(
            isOn: { kind in
                switch kind { case .image: ClipboardWatcher.isEnabled; case .text: TextClipboardWatcher.isEnabled; case .link: LinkHistory.isEnabled }
            },
            turnOn: { [weak self] kind in
                switch kind { case .image: self?.setClipboard(true); case .text: self?.setTextCapture(true); case .link: self?.setLinkCapture(true) }
            })
        let window = QuickPanelWindow(model: model, capture: capture, reduceMotion: reduceMotion)
        window.onCommand = { [weak self] in self?.perform($0) }
        window.onTeach = { [weak self] in self?.teach($0, byKey: $1) }
        window.onResignKey = { [weak self] in self?.closePanelIfAbandoned() }
        window.onBeforeMouseKeyFocus = { [weak self] in self?.capturePasteTarget() }
        model.onVisibleLinks = { [weak self] in self?.metadataService?.request($0) }
        for notice in [line.$notice, line.texts.$notice, line.links.$notice] {
            notice.sink { [weak self] in if let message = $0 { self?.showNotice(message) } }.store(in: &cancellables)
        }
        quickPanel = window
        return window
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        EditingMenu.install(onSettings: { [weak self] in self?.showSettings() })
        if startupError != nil { setUpStatusItem(); DispatchQueue.main.async { [weak self] in self?.showStartupFailure() }; return }
        installQuickPanel()
        line.onFlushPreview = { [weak self] in
            guard let self else { return true }
            return self.flushPreviewEdits() && (self.libraryController?.flush() ?? true)
        }
        let historyTimer = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.line.prune() }
        }
        RunLoop.main.add(historyTimer, forMode: .common)
        self.historyTimer = historyTimer

        if watchesFiles {
            if Inbox.isEnabled { Inbox.apply() }
            startWatcher()
        }
        restoreSettingsOnTermination()

        capture.connect([clipboardWatcher, textWatcher])
        capture.applicationActivated(NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        if ClipboardWatcher.isEnabled { clipboardWatcher.start() }
        refreshTextSources()
        capture.$pausedUntil.receive(on: RunLoop.main).sink { [weak self] _ in self?.updateStatusIcon() }.store(in: &cancellables)

        registerShortcut()

        registerCopyShortcut(line.copyLatestShortcut, persist: false)
        registerLibraryShortcut(line.libraryShortcut, persist: false)
        for kind in CaptureShortcut.allCases { registerCaptureShortcut(line.captureShortcut(kind), for: kind, persist: false) }
        setUpStatusItem()
        setUpAutomaticUpdates()
        _ = protectedItems
        if let store = line.library {
            let search = LibraryImageSearch(store: store); imageSearch = search; store.imageSearch = search; search.start()
        }

        line.$items.receive(on: RunLoop.main).sink { [weak self] _ in self?.updateStatusIcon() }.store(in: &cancellables)
        line.texts.$entries.receive(on: RunLoop.main).sink { [weak self] _ in self?.updateStatusIcon() }.store(in: &cancellables)
        line.links.$entries.receive(on: RunLoop.main).sink { [weak self] _ in
            self?.updateStatusIcon()
            // A fetched title or thumbnail reaches an open link preview.
            if let session = self?.previewSession, session.kind == .link { self?.refreshPreview() }
        }.store(in: &cancellables)

        let workspace = NSWorkspace.shared.notificationCenter
        // A watched folder on a volume mounted later is picked up without a restart.
        workspace.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.watchesFiles, Set(Self.existingExtraFolders.map(\.path)) != Set(self.folderWatchers.map(\.folder.path)) else { return }
                self.startWatcher()
            }
        }
        workspace.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let self, let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                self.capture.applicationActivated(app.bundleIdentifier)
                guard !self.isPasting, !self.isOpeningProtected else { return }
                self.directPaste.recordActivation(app.processIdentifier)
            }
        }
        // The panel belongs to the Space it was opened on.
        workspace.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isRevealed, self.quickPanel?.isOnActiveSpace == false else { return }
                self.closePanelAndItsWindows(restoreApplication: false)
            }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isRevealed, let panel = self.quickPanel,
                      let visible = (panel.screen ?? QuickPanelWindow.screenUnderPointer())?.visibleFrame else { return }
                panel.setFrame(QuickPanelWindow.frame(in: visible), display: true)
            }
        }

        let firstRun = !UserDefaults.standard.bool(forKey: "welcomed")
        UserDefaults.standard.set(true, forKey: "welcomed")
        // The first run shows the panel once, after the question about screenshots.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self else { return }
            if self.watchesFiles && !Inbox.wasOffered { self.offerInbox() }
            let showPanel = { [weak self] in if let self, firstRun && !self.isRevealed { self.toggle() } }
            let model = self.permissionsModel()
            if self.watchesFiles && PermissionsWindow.shouldOffer(model, defaults: .standard) { self.showPermissions(model, then: showPanel) } else { showPanel() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        appUpdates.stopAutomaticChecks()
        if let updateWakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(updateWakeObserver) }
        directPaste.cancel(); imageTextCopy?.cancel(); protectedClipboard.clearNow()
        imageSearch?.stop()
        _ = preview?.flushEdits(); _ = textPreview?.flushEdits()
        _ = libraryController?.flush(); metadataService?.stop()
        clipboardWatcher.stop()
        textWatcher.stop()
        historyTimer?.invalidate()
        if Inbox.isEnabled { Inbox.restore() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if !flushPreviewEdits() || libraryController?.flush() == false { preview?.show(); textPreview?.show(); return .terminateCancel }
        guard recording.isRecording else { return .terminateNow }
        // The recording is saved first.
        recording.finish { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    // MARK: Inbox mode

    private func startWatcher() {
        watcher?.stop()
        safetyWatcher?.stop()
        safetyWatcher = nil
        watcher = ScreenshotWatcher(
            onNew: { [weak self] url in self?.receiveFromScreenshotFolder(url) },
            onChange: { [weak self] in self?.line.prune() })
        watcher.start()
        if Inbox.isEnabled, watcher.folder.standardizedFileURL != ScreenshotWatcher.desktop.standardizedFileURL {
            let safety = ScreenshotWatcher(
                folder: ScreenshotWatcher.desktop,
                onNew: { [weak self] url in
                    log.notice("Screenshot landed on the Desktop despite inbox mode: \(url.lastPathComponent, privacy: .public)")
                    self?.receiveFromScreenshotFolder(url)
                },
                onChange: { [weak self] in self?.line.prune() })
            safety.start()
            safetyWatcher = safety
        }
        folderWatchers.forEach { $0.stop() }
        folderWatchers = []
        // A folder may also be watched for screenshots, like the Desktop; an
        // image both report is added once.
        for folder in Self.existingExtraFolders {
            let extra = ScreenshotWatcher(
                folder: folder, anyImage: true,
                onNew: { [weak self] url in self?.hangCapture(url) },
                onChange: { [weak self] in self?.line.prune() })
            extra.start()
            folderWatchers.append(extra)
        }
    }

    /// Up to three folders: enough for another screenshot app or an export
    /// folder, few enough that screenshots still have room in the history.
    static let maxExtraFolders = 3

    /// The folders from "Also watch folders". New images in them are added like
    /// screenshots; taking one down leaves the file there. A folder on an
    /// unmounted volume stays listed (and saved) until the user removes it.
    static var extraFolders: [URL] {
        get { (UserDefaults.standard.stringArray(forKey: "extraFolders") ?? []).map { URL(fileURLWithPath: $0, isDirectory: true) } }
        set { UserDefaults.standard.set(newValue.map(\.path), forKey: "extraFolders") }
    }

    /// The listed folders that exist right now, which are the ones to watch.
    static var existingExtraFolders: [URL] {
        extraFolders.filter { (folder: URL) -> Bool in
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir) && isDir.boolValue
        }
    }

    private func chooseExtraFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L("Watch")
        panel.message = L("New images saved to this folder will be added to the history.")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url, Self.extraFolders.count < Self.maxExtraFolders,
              !Self.extraFolders.contains(where: { $0.standardizedFileURL == url.standardizedFileURL }) else { return }
        Self.extraFolders.append(url)
        if watchesFiles { startWatcher() }
    }

    private func setInbox(_ on: Bool) {
        guard watchesFiles else { return }
        Inbox.isEnabled = on
        if on { Inbox.apply() } else { Inbox.restore() }
        startWatcher()
    }

    /// Asked once. Changing system settings is the user's call, never ours.
    private func permissionsModel() -> PermissionsModel {
        PermissionsModel { [weak self] permission in
            switch permission { case .accessibility: self?.showPastePermission(); case .screenRecording: RecordingPermission.request() }
        }
    }
    private func showPermissions(_ model: PermissionsModel, then next: @escaping () -> Void = {}) {
        let window = PermissionsWindow(model: model); permissionsWindow = window
        model.onReopen = { do { try LanguagePreferences.reopen() } catch { log.error("Could not reopen") } }
        window.onClose = { [weak self] in self?.permissionsWindow = nil; self?.settingsController?.model.refresh(); next() }
        window.show()
    }
    private func offerInbox() {
        Inbox.wasOffered = true
        let alert = NSAlert()
        alert.messageText = L("Let Heybe handle your screenshots?")
        alert.informativeText = L(
            "Screenshots will go straight to the history, be copied automatically and appear on a Heybe card instead of the floating thumbnail. They will not pile up on your Desktop. Drag one to a folder to keep a copy there. You can turn this off in Settings, and your settings come back when Heybe quits.")
        alert.addButton(withTitle: L("Turn on"))
        alert.addButton(withTitle: L("Not now"))
        if let icon = NSImage(named: "Tendedero") ?? NSApp.applicationIconImage { alert.icon = icon }
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { setInbox(true) }
    }

    private func chooseExcludedApps() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]; panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = L("Exclude")
        guard panel.runModal() == .OK else { return }
        capture.exclude(panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier })
    }

    /// Watching the clipboard remains opt in through Settings.
    private func setClipboard(_ on: Bool) {
        ClipboardWatcher.isEnabled = on
        if on { clipboardWatcher.start() } else { clipboardWatcher.stop() }
        updateStatusIcon()
    }

    /// Quitting from the menu or logging out runs applicationWillTerminate.
    /// A plain kill does not, so settings are also restored on those signals.
    private func restoreSettingsOnTermination() {
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [weak self] in
                guard self?.flushPreviewEdits() ?? true else { return }
                guard self?.libraryController?.flush() ?? true else { return }
                if Inbox.isEnabled { Inbox.restore() }
                exit(0)
            }
            source.resume()
            signalSources.append(source)
        }
    }

    // MARK: Showing and hiding

    /// A new screenshot or copied image only changes data.
    func hangCapture(_ url: URL) { line.hang(url) }

    /// The card and the automatic copy replace the macOS thumbnail, which is
    /// only turned off while Heybe handles screenshots.
    private func receiveFromScreenshotFolder(_ url: URL) {
        // What Heybe captured itself is added when it is saved.
        guard !line.historyFiles.isOwnRecording(url), !line.historyFiles.isOwnScreenshot(url) else { return }
        if Inbox.isEnabled { receiveScreenshot(url) } else { hangCapture(url) }
    }
    private var screenshotCardSettings: ScreenshotCardSettings { .init(defaults: line.library?.defaults ?? .standard) }

    func receiveScreenshot(_ url: URL) {
        guard let id = line.hang(url) else { return }
        // Copied images are stored in the same folder.
        guard !line.historyFiles.isClipboardCopy(url) else { return }
        let settings = screenshotCardSettings
        let copied = settings.copiesAutomatically && !isRecordingFile(url) && copyScreenshot(id, url: url)
        if settings.showsCard { showCard(id, url: url, copied: copied) }
    }
    private func showCard(_ id: UUID, url: URL, copied: Bool = false, format: RecordingFormat = .video) {
        let isRecording = isRecordingFile(url)
        screenshotCard?.dismiss()
        let card = ScreenshotCard(itemID: id, fileURL: url, image: makeThumbnail(url, maxPixels: 480), isRecording: isRecording, copied: copied,
            lifetime: isRecording ? 12 : ScreenshotCard.defaultLifetime)
        card.onOpen = { [weak self] in self?.openFromScreenshotCard(id) }
        card.onCopy = { [weak self, weak card] in
            guard let self, let card else { return }
            if self.copyScreenshot(id, url: url) { card.showCopied() } else { card.report(L("Could not copy selected items")) }
        }
        card.onCopyText = { [weak self, weak card] in
            guard let self, let card else { return }
            card.report(L("Reading image text…"))
            self.textPasteID = nil
            self.imageTextCopy?.copy(id) { [weak self, weak card] in
                if let self { card?.report(self.imageTextMessage($0)) }
            }
        }
        card.onCopyGIF = { [weak self, weak card] in self?.copyGIF(id) { card?.report($0) } }
        card.onTrim = { [weak self] in self?.trimFromCard(id, as: format) }
        card.onClose = { [weak self, weak card] in if self?.screenshotCard === card { self?.screenshotCard = nil } }
        screenshotCard = card
        card.present(on: QuickPanelWindow.screenUnderPointer())
    }
    // MARK: Recording a window or area

    private func showPicker(symbol: String, format: String = "", done: @escaping (RecordingTarget?) -> Void) -> RecordingPicker {
        screenshotPicker?.close(); screenshotPicker = nil
        // An open panel would be captured instead of the window behind it.
        if isRevealed { closePanelAndItsWindows(restoreApplication: true) }
        screenshotCard?.dismiss()
        let picker = RecordingPicker(windows: RecordingWindow.onScreen(), symbol: symbol, format: format, done: done)
        picker.show()
        return picker
    }
    /// The shortcut: shows the choice, or takes it away again.
    func toggleScreenshot() {
        if let screenshotPicker { screenshotPicker.close(); self.screenshotPicker = nil; return }
        if recording.state == .picking { recording.toggle() }
        guard line.library != nil, RecordingPermission.check() else { return }
        screenshotPicker = showPicker(symbol: "camera.viewfinder") { [weak self] target in
            self?.screenshotPicker = nil
            if let target { self?.takeScreenshot(of: target) }
        }
    }
    func takeScreenshot(of target: RecordingTarget) {
        Task { [weak self] in
            guard let self else { return }
            do {
                let (image, scale) = try await self.takePicture(target), folder = self.line.historyFiles.inbox
                let url = try await Task.detached { try WindowScreenshot.save(image, scale: scale, in: folder) }.value
                self.receiveScreenshot(url)
            } catch {
                log.error("Screenshot failed: \(error.localizedDescription, privacy: .private)")
                guard self.isolatedCopyBoard == nil else { return }
                let alert = NSAlert(); alert.messageText = L("The screenshot could not be taken")
                alert.informativeText = L("The window may have closed. Try again.")
                NSApp.activate(ignoringOtherApps: true); alert.runModal()
            }
        }
    }
    private func toggleCapture(_ kind: CaptureShortcut) {
        switch kind { case .screenshot: toggleScreenshot(); case .gif: toggleRecording(as: .gif); case .video: toggleRecording(as: .video) }
    }
    enum RecordingFormat { case gif, video }
    /// Either shortcut stops a running recording; its format stays the chosen one.
    private func toggleRecording(as format: RecordingFormat) {
        let isOther = format != recordingFormat
        if recording.state == .picking, isOther { recording.toggle() }
        if recording.state == .idle { recordingFormat = format }
        recording.toggle()
    }
    private func makeRecording() -> RecordingSession {
        let session = RecordingSession(folder: line.historyFiles.inbox, capture: ScreenRecorder(), isAllowed: { RecordingPermission.check() }) { [weak self] done in
            let isGIF = self?.recordingFormat == .gif
            let picker = self?.showPicker(symbol: isGIF ? "record.circle" : "video", format: isGIF ? "GIF" : "", done: done)
            return { picker?.close() }
        }
        session.onStateChange = { [weak self] in self?.updateRecordingStatus() }
        session.onRecorded = { [weak self] in if let self { self.receiveRecording($0, as: self.recordingFormat) } }
        session.onFailure = { [weak self] in
            let alert = NSAlert(); alert.messageText = L("The recording could not be made")
            alert.informativeText = L("The window may have closed, or macOS stopped the recording. Try again.")
            NSApp.activate(ignoringOtherApps: true); alert.runModal()
            self?.updateStatusIcon()
        }
        return session
    }
    /// A finished recording: history, the card, and the clipboard in the chosen format.
    func receiveRecording(_ url: URL, as format: RecordingFormat) {
        guard let id = line.hang(url) else { return }
        offerRecording(id, url: url, as: format)
    }
    private func offerRecording(_ id: UUID, url: URL, as format: RecordingFormat) {
        let copies = screenshotCardSettings.copiesAutomatically
        showCard(id, url: url, copied: format == .video && copies && copyScreenshot(id, url: url), format: format)
        guard format == .gif, let card = screenshotCard else { return }
        let board = isolatedCopyBoard ?? .general, changes = board.changeCount
        card.report(L("Making the GIF…"))
        Task { [weak self, weak card] in
            guard let self else { return }
            guard let bytes = try? await self.makeGIF(id) else { card?.report(L("The GIF could not be made")); return }
            let size = "GIF " + ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
            // Something copied while the GIF was made is newer and stays.
            guard copies, board.changeCount == changes, self.putGIFOnClipboard(id) else { card?.report(size); return }
            card?.report(L("GIF copied") + " · " + size)
        }
    }
    private func putGIFOnClipboard(_ id: UUID) -> Bool {
        guard let items = try? ClipboardTransfer.gifItems(line.historyFiles.gifFile(for: id)),
              ClipboardTransfer.write(items, to: isolatedCopyBoard ?? .general) else { return false }
        try? line.library?.markCopied([id])
        return true
    }
    /// One GIF per video. A request during the work waits for the same result.
    private func makeGIF(_ id: UUID) async throws -> Int {
        if let running = gifs[id] { return try await running.value }
        guard let record = try line.library?.item(id), let video = record.fileURL, isRecordingFile(video), line.historyFiles.isRegularFile(video) else { throw RecordingGIF.Failure.unreadable }
        let target = line.historyFiles.gifFile(for: id)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if gifSources[id] == video, let size = try? FileManager.default.attributesOfItem(atPath: target.path)[.size] as? Int { return size }
        let task = Task { try await RecordingGIF.write(video, to: target) }
        gifs[id] = task; defer { gifs[id] = nil }
        let size = try await task.value
        gifSources[id] = video; return size
    }
    func copyGIF(_ id: UUID, report: @escaping (String) -> Void) {
        report(L("Making the GIF…"))
        Task { [weak self] in
            guard let self else { return }
            guard (try? await self.makeGIF(id)) != nil else { report(L("The GIF could not be made")); return }
            report(self.putGIFOnClipboard(id) ? L("GIF copied") : L("Could not copy selected items"))
        }
    }
    private func trimFromCard(_ id: UUID, as format: RecordingFormat) {
        guard let store = line.library, let url = (try? store.item(id))?.fileURL else { return }
        gifs[id]?.cancel(); screenshotCard?.dismiss()
        Trim.shared.edit(id, store: store, size: makeThumbnail(url, maxPixels: 720)?.size ?? NSSize(width: 720, height: 450)) { [weak self] in
            guard let self, let trimmed = (try? store.item(id))?.fileURL else { return }
            self.offerRecording(id, url: trimmed, as: format)
        }
    }
    static func clock(_ seconds: TimeInterval) -> String { let whole = Int(seconds.rounded()); return String(format: "%d:%02d", whole / 60, whole % 60) }
    /// While recording, the menu bar shows the time and a click stops.
    private func updateRecordingStatus() {
        recordingClock?.invalidate(); recordingClock = nil
        guard let item = statusItem else { return }
        guard recording.isRecording else {
            item.length = NSStatusItem.squareLength; item.button?.title = ""; item.button?.imagePosition = .imageOnly
            item.button?.target = nil; item.button?.action = nil; item.menu = statusMenu
            updateStatusIcon(); return
        }
        item.menu = nil; item.length = NSStatusItem.variableLength
        item.button?.target = self; item.button?.action = #selector(stopRecording)
        item.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular); item.button?.imagePosition = .imageLeading
        showRecordingTime()
        let clock = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.showRecordingTime() } }
        RunLoop.main.add(clock, forMode: .common); recordingClock = clock
    }
    private func showRecordingTime() {
        guard let button = statusItem?.button else { return }
        button.image = NSImage(systemSymbolName: "stop.circle.fill", accessibilityDescription: nil)
        button.appearsDisabled = false; button.contentTintColor = .systemRed
        if case let .recording(since) = recording.state { button.title = " " + Self.clock(Date().timeIntervalSince(since)) } else { button.title = " …" }
        button.toolTip = L("Stop recording"); button.setAccessibilityLabel(L("Stop recording"))
    }
    @objc private func stopRecording() { recording.toggle() }
    private func registerCaptureShortcut(_ value: KeyShortcut?, for kind: CaptureShortcut, persist: Bool = true) {
        defer { clearResolvedShortcutWarning() }
        guard let value else { captureHotKeys.removeValue(forKey: kind)?.invalidate(); if persist { line.saveCaptureShortcut(nil, for: kind) }; return }
        if captureHotKeys[kind]?.isRegistered == true && value == line.captureShortcut(kind) { return }
        let replacement = HotKey(keyCode: value.keyCode, modifiers: value.modifiers) { [weak self] in self?.toggleCapture(kind) }
        guard replacement.isRegistered else {
            if persist { let alert = NSAlert(); alert.messageText = L("Shortcut unavailable; the previous shortcut is kept"); alert.runModal() }
            return
        }
        captureHotKeys[kind]?.invalidate(); captureHotKeys[kind] = replacement; if persist { line.saveCaptureShortcut(value, for: kind) }
    }
    private func recordCaptureShortcut(_ kind: CaptureShortcut) {
        shortcutRecorder?.window.close(); let recorder = ShortcutRecorder(); shortcutRecorder = recorder
        recorder.onRestoreFailure = { [weak self] in self?.reportShortcutRestoreFailure() }
        recorder.onFinish = { [weak self] value in self?.shortcutRecorder = nil; if let value { self?.registerCaptureShortcut(value, for: kind) }; self?.settingsController?.model.refresh() }
        recorder.show()
    }

    /// Copies without saving edits first: a screenshot must not finish a crop
    /// that is still open in the editor.
    private func copyScreenshot(_ id: UUID, url: URL) -> Bool {
        guard let items = try? ClipboardTransfer.imageItems([url]),
              ClipboardTransfer.write(items, to: isolatedCopyBoard ?? .general) else { return false }
        try? line.library?.markCopied([id])
        return true
    }
    private func openFromScreenshotCard(_ id: UUID) {
        screenshotCard?.dismiss()
        guard let model = panelModel else { return }
        // The preview walks the panel's list, which is loaded only once the panel was open.
        if !isRevealed { model.reset() }
        model.whenSettled { [weak self] in
            guard let self else { return }
            self.showPanelPreview(id)
            guard self.previewSession?.currentID == id, let preview = self.preview else { return }
            self.editedScreenshotID = id
            preview.beginMarkup()
        }
    }

    @objc func toggle() {
        if isRevealed { closePanelAndItsWindows() } else { setRevealed(true) }
    }

    private func closePanelAndItsWindows(restoreApplication: Bool = true) {
        // Unsaved edits that cannot be stored keep their preview open.
        guard flushPreviewEdits() else { return }
        setRevealed(false, restoreApplication: restoreApplication); closePreview()
    }
    /// Hiding a parent only hides its child windows: left open, a picker would
    /// come back later with the items it was opened for.
    private func closePickers(of parents: [NSWindow]) {
        for window in [commandPalette?.window, pinFolderPicker?.window, tagPicker?.window, nameAndPinPicker?.window] {
            if let window, let parent = window.parent, parents.contains(parent) { window.close() }
        }
    }

    func setRevealed(_ on: Bool, restoreApplication: Bool = true, fromMenu: Bool = false) {
        // While macOS asks who is there, the panel can close but not open over another app.
        guard on != isRevealed, !(on && isOpeningProtected), let panel = quickPanel, let model = panelModel else { return }
        if !on { panelDismissals += 1 }
        isRevealed = on; textPasteID = nil
        if on {
            withPasteTargetForFocusHandoff {
                model.reset()
                model.notice = unseenNotice; unseenNotice = nil
                model.tip = model.coach.startOpening(fromMenu: fromMenu)
                panel.present(on: QuickPanelWindow.screenUnderPointer())
                panel.focusSearch()
            }
        } else {
            let hadFocus = panel.isKeyWindow || panel.childWindows?.contains { $0.isKeyWindow } == true, application = previousApplication
            previousApplication = nil
            closePickers(of: [panel, previewWindow].compactMap { $0 })
            panel.dismiss()
            if hadFocus && restoreApplication { application?.activate(options: []) }
        }
    }

    private func focusPanel() {
        guard isRevealed, let quickPanel else { return }
        quickPanel.makeKeyAndOrderFront(nil); quickPanel.focusSearch()
    }

    /// Windows and questions that belong to the panel's work: while one is
    /// open, the panel waits behind it.
    private var ownedWindowIsOpen: Bool {
        previewWindow != nil || protectedWindow != nil || isOpeningProtected || commandPalette != nil || pinFolderPicker != nil || tagPicker != nil || nameAndPinPicker != nil
            || shortcutRecorder != nil || operationBusy || isPasting || NSApp.modalWindow != nil
            || (QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible)
    }

    /// A click elsewhere closes the panel. The window taking over becomes key
    /// only after this one resigned, so the decision waits one turn.
    private func closePanelIfAbandoned() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isRevealed, self.quickPanel?.isKeyWindow == false, !self.ownedWindowIsOpen else { return }
            self.setRevealed(false, restoreApplication: false)
        }
    }

    /// Gives focus back to the window a palette or picker was opened from.
    private func focusReturn(to parent: NSWindow?) -> () -> Void {
        { [weak self, weak parent] in
            if let parent, parent.isVisible { parent.makeKeyAndOrderFront(nil) }
            self?.closePanelIfAbandoned()
        }
    }

    // MARK: Panel commands

    private func perform(_ command: QuickPanelCommand) {
        guard let model = panelModel else { return }
        if model.showsShortcuts {
            // The rows are out of sight, so no key may act on them.
            model.showsShortcuts = false
            switch command { case .filter, .pinnedOnly, .library, .settings, .actions: break; default: return }
        }
        switch command {
        case let .move(delta, extending): model.move(delta, extending: extending)
        case let .filter(delta): model.cycleKind(delta)
        case .pinnedOnly: model.togglePinnedOnly()
        case .library: showLibrary()
        case .settings: showSettings()
        case .cancel: if model.query.isEmpty { setRevealed(false) } else { model.setQuery("") }
        case .copyAndClose, .copy, .paste, .pasteText, .copySlot, .preview, .edit, .pin, .remove, .undo, .actions, .openLink:
            // These act on a row, so they wait until the rows match the query.
            model.whenSettled { [weak self] in
                guard let self, self.isRevealed else { return }
                self.performOnRows(command, model: model)
            }
        }
    }

    /// Counts a key that is about to do something, and names the key after the
    /// same thing was done another way.
    private func teach(_ command: QuickPanelCommand, byKey: Bool) {
        guard let model = panelModel else { return }
        if byKey { model.tip = nil }
        guard !model.showsShortcuts, let shortcut = TaughtShortcut(command), hasEffect(command, model: model) else { return }
        if byKey { model.coach.recordUse(shortcut) }
        // The Actions button and the edit button carry their key already.
        else if shortcut != .actions, shortcut != .edit { teach(shortcut) }
    }
    private func teach(_ shortcut: TaughtShortcut) {
        if let tip = panelModel?.coach.suggest(shortcut) { panelModel?.tip = tip }
    }
    private func hasEffect(_ command: QuickPanelCommand, model: QuickPanelModel) -> Bool {
        switch command {
        case let .copySlot(slot): model.id(atVisibleSlot: slot) != nil
        case .edit: model.editableRow != nil
        case .undo: model.store.canUndoShelfRemoval
        case .openLink: model.actionIDs.count == 1 && model.rows.first { $0.id == model.actionIDs.first }?.kind == .link
        case .copy, .copyAndClose, .paste, .pasteText, .pin, .remove, .preview, .actions: !model.actionIDs.isEmpty
        default: true
        }
    }
    /// The panel's key for something chosen from its Actions list.
    private static func taught(_ action: ActionBarAction) -> TaughtShortcut? {
        switch action {
        case .keyboard(.copy): .copyOnly
        case .keyboard(.paste): .paste
        case .keyboard(.pasteImageText): .pasteText
        case .keyboard(.preview): .preview
        case .keyboard(.markup), .keyboard(.editText): .edit
        case .keyboard(.pin): .pin
        case .keyboard(.pinnedOnly): .pinnedOnly
        case .keyboard(.removeFromLine): .remove
        case .keyboard(.undoRemoveFromLine): .undo
        case .keyboard(.open): .openLink
        case .keyboard(.library): .library
        case .menu(.settings): .settings
        default: nil
        }
    }

    private func showShortcutList() {
        setRevealed(true)
        guard isRevealed else { return }
        panelModel?.showsShortcuts = true; focusPanel()
    }

    private func performOnRows(_ command: QuickPanelCommand, model: QuickPanelModel) {
        if performOnProtectedRow(command, model: model) { return }
        switch command {
        case .copyAndClose: if copyFromPanel(model.actionIDs) { dismissAfterCopy() }
        case .copy: if copyFromPanel(model.actionIDs) { flashCopied() }
        case let .copySlot(slot):
            if let id = model.id(atVisibleSlot: slot), copyFromPanel([id]) { dismissAfterCopy() }
        case .paste: pasteItems(model.actionIDs)
        case .pasteText:
            // Anything but a single image already is its own text.
            if let row = model.editableRow, row.kind == .image { pasteImageText(row.id) } else { pasteItems(model.actionIDs) }
        case .preview: if let id = model.focusedID { showPanelPreview(id) }
        case .edit:
            guard let id = model.editableRow?.id else { return }
            showPanelPreview(id)
            if previewDisplayedID == id { preview?.beginMarkup(); textPreview?.beginEditing() }
        case .pin: model.togglePin()
        case .remove: model.removeFromList()
        case .undo: model.undoRemoval()
        case .actions: showCommands(origin: .panel)
        case .openLink:
            guard model.actionIDs.count == 1, let id = model.actionIDs.first, let url = (try? model.store.item(id))?.linkURL else { return }
            setRevealed(false, restoreApplication: false); ExternalOpen.openWebURL(url)
        default: break
        }
    }

    /// A single protected item takes its own way, with a prompt, for every
    /// command that needs its content.
    private func performOnProtectedRow(_ command: QuickPanelCommand, model: QuickPanelModel) -> Bool {
        let ids: [UUID]
        switch command {
        case let .copySlot(slot): ids = model.id(atVisibleSlot: slot).map { [$0] } ?? []
        case .preview: ids = model.focusedID.map { [$0] } ?? []
        case .copyAndClose, .copy, .paste, .pasteText: ids = model.actionIDs
        default: return false
        }
        guard let id = protectedID(ids) else { return false }
        switch command {
        case .paste, .pasteText: pasteProtected(id)
        case .preview: showProtected(id)
        default: copyProtected(id, closesPanel: command != .copy)
        }
        return true
    }

    // MARK: Protected items

    private func protectedID(_ ids: [UUID]) -> UUID? {
        guard ids.count == 1, let id = ids.first, protectedItems?.isProtected(id) == true else { return nil }
        return id
    }
    /// The prompt belongs to macOS and takes the keyboard. Until it is answered,
    /// app switches must not replace the paste target or close the panel.
    private func withProtected(_ work: @escaping (ProtectedItems) async throws -> Void) {
        guard let protectedItems, !isOpeningProtected, flushPreviewEdits(), libraryController?.flush() ?? true else { return }
        isOpeningProtected = true
        Task { [weak self] in
            var failure: Error?
            do { try await work(protectedItems) } catch { failure = error }
            guard let self else { return }
            self.isOpeningProtected = false
            guard let failure else { return }
            if failure as? ProtectedVault.Failure != .cancelled { self.reportActionStatus(failure.localizedDescription) }
            self.focusPanel()
        }
    }
    private func copyProtected(_ id: UUID, closesPanel: Bool) {
        withProtected { [weak self] items in
            let content = try await items.open(id)
            guard let self else { return }
            let board = self.isolatedCopyBoard ?? .general
            guard ClipboardTransfer.write(ProtectedClipboard.items(content), to: board) else { throw ClipboardTransfer.Failure.unreadableImage }
            self.protectedClipboard.clearLater(board)
            try? self.line.library?.markCopied([id])
            if closesPanel, self.isRevealed { self.dismissAfterCopy() }
            else { self.reportActionStatus(L("Copied. The clipboard is cleared in 30 seconds.")); self.focusPanel() }
        }
    }
    private func pasteProtected(_ id: UUID) {
        let dismissals = panelDismissals
        withProtected { [weak self] items in
            let content = try await items.open(id)
            guard let self, let store = self.line.library else { return }
            // Closing the panel during the prompt calls the paste off.
            guard dismissals == self.panelDismissals else { throw ProtectedVault.Failure.cancelled }
            await self.directPaste.waitForTarget()
            self.paste(ProtectedClipboard.items(content), of: [id], store: store) { [weak self] in
                guard let self else { return }
                self.protectedClipboard.clearLater(self.isolatedCopyBoard ?? .general)
            }
        }
    }
    private func showProtected(_ id: UUID) {
        withProtected { [weak self] items in
            let content = try await items.open(id)
            guard let self else { return }
            self.protectedWindow?.close()
            let window = ProtectedItemWindow(title: (try? self.line.library?.item(id))?.displayTitle ?? L("Protected item"), text: content.text)
            window.onCopy = { [weak self] in
                guard let self else { return }
                let board = self.isolatedCopyBoard ?? .general
                if ClipboardTransfer.write(ProtectedClipboard.items(content), to: board) { self.protectedClipboard.clearLater(board) }
            }
            window.onClose = { [weak self] byUser in
                self?.protectedWindow = nil
                if byUser { self?.focusPanel() } else { self?.closePanelIfAbandoned() }
            }
            self.protectedWindow = window
            NSApp.activate(ignoringOtherApps: true); window.present(over: self.openPanel ?? self.libraryController?.window)
        }
    }
    private func hideContent(_ id: UUID) {
        guard let protectedItems, flushPreviewEdits(), libraryController?.flush() ?? true, let record = try? line.library?.item(id) else { return }
        capturePasteTarget(); operationBusy = true
        defer { operationBusy = false; if previewWindow == nil { focusPanel() } }
        guard let name = ProtectedItemPrompts.name(suggestion: record.shelfName ?? "") else { return }
        do {
            if protectedItems.vault.needsSetup {
                let code = RecoveryCode.make()
                guard ProtectedItemPrompts.confirmRecoveryCode(code, clipboard: protectedClipboard) else { return }
                try protectedItems.vault.create(recoveryCode: code)
            }
            // An open preview still shows the readable content.
            closePreview(); libraryController?.dismissPreviews()
            try protectedItems.hide(id, name: name)
            reportActionStatus(L("The content is now protected."))
        } catch { reportActionStatus(error.localizedDescription) }
    }
    private func newRecoveryCode() {
        withProtected { [weak self] items in
            guard let self else { return }
            let code = RecoveryCode.make()
            do {
                try await items.vault.replaceRecoveryCode(with: code, reason: L("make a new recovery code"), confirm: { ProtectedItemPrompts.confirmRecoveryCode(code, clipboard: self.protectedClipboard) })
                ProtectedItemPrompts.inform(L("The new recovery code works now. The old one no longer does."))
            } catch ProtectedVault.Failure.cancelled { throw ProtectedVault.Failure.cancelled }
            catch {
                // The user may already have written the new code down.
                ProtectedItemPrompts.inform(L("The recovery code was not changed. Keep using the previous one."), error.localizedDescription)
                throw ProtectedVault.Failure.cancelled
            }
        }
    }
    private func restoreProtected() {
        guard let vault = protectedItems?.vault, let code = ProtectedItemPrompts.recoveryCode() else { return }
        do {
            let damaged = try vault.restore(recoveryCode: code)
            ProtectedItemPrompts.inform(L("Protected items open on this Mac again."), damaged == 0 ? "" : String(format: L("Damaged items that could not be opened: %d"), damaged))
        }
        catch { ProtectedItemPrompts.inform(error.localizedDescription) }
    }

    private func copyFromPanel(_ ids: [UUID]) -> Bool {
        guard flushPreviewEdits(), libraryController?.flush() ?? true else { return false }
        return panelModel?.copy(ids) == true
    }

    private func flashCopied() {
        let message = L("Copied")
        panelModel?.notice = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            if self?.panelModel?.notice == message { self?.panelModel?.notice = nil }
        }
    }

    private func showNotice(_ message: String) {
        if isRevealed { panelModel?.notice = message } else { unseenNotice = message }
    }

    private func reportShortcutRestoreFailure() {
        let warning = L("A shortcut could not be restored after recording. Choose another combination in Settings.")
        shortcutRestoreWarning = warning; line.notice = warning
        settingsController?.model.shortcutWarning = warning
    }
    private func clearResolvedShortcutWarning() {
        guard shortcutRestoreWarning != nil,
              Shortcut.current == nil || hotKey?.isRegistered == true,
              line.libraryShortcut == nil || libraryHotKey?.isRegistered == true,
              CaptureShortcut.allCases.allSatisfy({ line.captureShortcut($0) == nil || captureHotKeys[$0]?.isRegistered == true }),
              line.copyLatestShortcut == nil || copyHotKey?.isRegistered == true else { return }
        if line.notice == shortcutRestoreWarning { line.notice = nil }
        shortcutRestoreWarning = nil; settingsController?.model.shortcutWarning = nil
    }

    // MARK: Shortcut

    private func registerShortcut() {
        defer { clearResolvedShortcutWarning() }
        hotKey = nil
        guard let shortcut = Shortcut.current else { return }
        hotKey = HotKey(shortcut) { [weak self] in
            guard let self else { return }
            if !self.isRevealed { self.panelModel?.coach.recordUse(.open) }
            self.toggle()
        }
    }

    private func changeShortcut() {
        // The recorder suspends every owned global shortcut, including its
        // current combination, and restores them before this completion runs.
        ToggleShortcutRecorder.shared.record(onRestoreFailure: { [weak self] in self?.reportShortcutRestoreFailure() }) { [weak self] result in
            guard let self else { return }
            if let result {
                let previous = Shortcut.current
                Shortcut.current = result
                self.registerShortcut()
                // Taken by another app: keep the one that worked.
                if result != nil && self.hotKey == nil {
                    NSSound.beep()
                    Shortcut.current = previous
                }
            }
            self.registerShortcut()
            self.settingsController?.model.refresh()
        }
    }

    // MARK: Menu bar

    private func setUpAutomaticUpdates() {
        guard watchesFiles, appUpdates.isConfigured else { return }
        updateNotifications.start()
        updateNotifications.onResponse = { [weak self] response in
            guard let self else { return }
            self.showUpdateSettings()
            switch response {
            case .show: break
            case .install(let build): self.appUpdates.installAvailableUpdate(expectedBuild: build)
            }
        }
        appUpdates.onUpdateAvailable = { [weak self] version, build in
            self?.updateNotifications.announce(version: version, build: build)
        }
        appUpdates.$automaticChecksEnabled.sink { [weak self] enabled in
            self?.updateNotifications.setEnabled(enabled)
        }.store(in: &cancellables)
        appUpdates.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in
            self?.updateStatusIcon()
        }.store(in: &cancellables)
        updateWakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.appUpdates.refresh() }
            }
        appUpdates.startAutomaticChecks()
    }

    private func showUpdateSettings() {
        showSettings()
        settingsController?.model.updatesRequest += 1
    }

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        updateStatusIcon()
        let menu = NSMenu()
        // Items say themselves whether they can be used.
        menu.autoenablesItems = false
        menu.delegate = self
        statusItem.menu = menu; statusMenu = menu
    }

    private var capturesAnything: Bool { ClipboardWatcher.isEnabled || TextClipboardWatcher.isEnabled || LinkHistory.isEnabled }

    /// The icon fills in while copied images or text are collected, so it shows at a
    /// glance that the clipboard is being watched. A pause sign shows a pause.
    private func updateStatusIcon() {
        guard recordingClock == nil else { return }
        let summary = StatusSummary(line: line), paused = capturesAnything ? capture.pauseDescription : nil
        statusItem?.button?.image = AppIdentity.icon(paused != nil ? HeybeIcon.paused : capturesAnything ? HeybeIcon.filled : HeybeIcon.outline, side: 18)
        let update = appUpdates.availableVersion != nil ? L("Update available") : nil
        statusItem?.button?.appearsDisabled = summary.count == 0 && update == nil && paused == nil
        statusItem?.button?.contentTintColor = update == nil ? nil : .systemBlue
        statusItem?.button?.toolTip = [AppIdentity.name, summary.description, paused, update].compactMap { $0 }.joined(separator: "\n")
        statusItem?.button?.setAccessibilityLabel([AppIdentity.name, summary.description, paused, update].compactMap { $0 }.joined(separator: ", "))
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let identity = NSMenuItem(title: AppIdentity.name, action: nil, keyEquivalent: "")
        identity.isEnabled = false
        menu.addItem(identity)
        menu.addItem(.separator())
        let toggleItem = ClosureMenuItem(isRevealed ? L("Hide panel") : L("Show panel")) { [weak self] in
            guard let self else { return }
            if self.isRevealed { self.toggle() } else { self.setRevealed(true, fromMenu: true) }
        }
        toggleItem.isEnabled = startupError == nil
        if let shortcut = Shortcut.current, shortcut.key.count == 1 {
            toggleItem.keyEquivalent = shortcut.key
            toggleItem.keyEquivalentModifierMask = shortcut.modifiers
        }
        menu.addItem(toggleItem)
        let library = ClosureMenuItem(L("Library…")) { [weak self] in self?.showLibrary() }; library.isEnabled = line.library != nil; menu.addItem(library)
        let actions = ClosureMenuItem(L("Actions") + "…  " + line.keyboardBindings.title(.commandPalette)) { [weak self] in self?.showCommands() }
        actions.image = NSImage(systemSymbolName: "command", accessibilityDescription: nil)
        actions.isEnabled = startupError == nil
        menu.addItem(actions)
        let shot = ClosureMenuItem(L("Screenshot of window or area") + (line.captureShortcut(.screenshot).map { "  " + $0.title } ?? "")) { [weak self] in self?.toggleScreenshot() }
        shot.image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: nil)
        shot.isEnabled = line.library != nil
        menu.addItem(shot)
        for (kind, title, symbol) in [(CaptureShortcut.gif, L("Record GIF of window or area"), "record.circle"), (.video, L("Record video of window or area"), "video")] {
            let record = ClosureMenuItem(title + (line.captureShortcut(kind).map { "  " + $0.title } ?? "")) { [weak self] in self?.toggleCapture(kind) }
            record.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            record.isEnabled = line.library != nil
            menu.addItem(record)
        }
        let copy = ClosureMenuItem(L("Copy latest image")) { [weak self] in self?.copyLatest() }
        copy.isEnabled = line.newestID != nil
        menu.addItem(copy)
        menu.addItem(ClosureMenuItem(L("Open screenshots folder")) { [weak self] in
            guard let self else { return }
            NSWorkspace.shared.open(self.watcher?.folder ?? self.line.historyFiles.inbox)
        })
        let pause = ClosureMenuItem(capture.pauseDescription.map { L("Resume clipboard") + " · " + $0 } ?? L("Pause clipboard for 1 hour")) { [weak self] in self?.capture.togglePause() }
        pause.isEnabled = startupError == nil && (capturesAnything || capture.pausedUntil != nil)
        menu.addItem(pause)
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(L("Settings…"), key: ",") { [weak self] in self?.showSettings() })
        if let version = appUpdates.availableVersion, let build = appUpdates.availableBuild {
            let install = ClosureMenuItem(L("Install update…") + " " + version) { [weak self] in
                guard let self else { return }
                self.showUpdateSettings()
                self.appUpdates.installAvailableUpdate(expectedBuild: build)
            }
            install.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: L("Update available"))
            install.isEnabled = watchesFiles && startupError == nil && !appUpdates.busy
            menu.addItem(install)
        }
        let updates = ClosureMenuItem(L("Check for updates…")) { [weak self] in
            guard let self else { return }
            self.showUpdateSettings()
            self.appUpdates.manualCheck()
        }
        updates.isEnabled = watchesFiles && startupError == nil && appUpdates.isConfigured
        menu.addItem(updates)
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(String(format: L("Quit %@"), AppIdentity.name), key: "q") { NSApp.terminate(nil) })
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    func showSettings() {
        guard startupError == nil else { showStartupFailure(); return }
        capturePasteTarget()
        if settingsController == nil {
            let model = SettingsModel(line: line, allowsSystemChanges: watchesFiles, updates: appUpdates, capture: capture)
            model.shortcutWarning = shortcutRestoreWarning
            model.onCommands = { [weak self] in self?.showCommands(origin: .application) }
            model.setImages = { [weak self] in self?.setClipboard($0) }
            model.setTexts = { [weak self] in self?.setTextCapture($0) }
            model.setLinks = { [weak self] in self?.setLinkCapture($0) }
            model.setMetadata = { [weak self] on in LinkMetadataService.isEnabled = on; if !on { self?.metadataService?.stop() } else { self?.metadataService?.request(self?.line.links.entries.map(\.id) ?? []) } }
            model.setLibraryShortcut = { [weak self] in self?.registerLibraryShortcut($0) }
            model.recordLibraryShortcut = { [weak self] in self?.recordLibraryShortcut() }
            model.setCaptureShortcut = { [weak self] in self?.registerCaptureShortcut($0, for: $1) }
            model.recordCaptureShortcut = { [weak self] in self?.recordCaptureShortcut($0) }
            model.showPermissions = { [weak self] in if let self { self.showPermissions(self.permissionsModel()) } }
            model.requestPastePermission = { [weak self] in self?.showPastePermission() }
            model.recordContextShortcut = { [weak self] in self?.recordContextShortcut($0) }
            model.openLibrary = { [weak self] in self?.showLibrary() }
            model.setScreenshots = { [weak self] in self?.setInbox($0) }
            model.addFolder = { [weak self] in self?.chooseExtraFolder() }
            model.hasProtectedItems = { [weak self] in self?.protectedItems?.vault.exists == true }
            model.newRecoveryCode = { [weak self] in self?.newRecoveryCode() }
            model.restoreProtected = { [weak self] in self?.restoreProtected() }
            model.addExcludedApps = { [weak self] in self?.chooseExcludedApps() }
            model.removeFolder = { [weak self] folder in
                Self.extraFolders.removeAll { $0.standardizedFileURL == folder.standardizedFileURL }
                if self?.watchesFiles == true { self?.startWatcher() }
            }
            model.changeToggleShortcut = { [weak self] in self?.changeShortcut() }
            model.setCopyShortcut = { [weak self] in self?.registerCopyShortcut($0) }
            model.recordCopyShortcut = { [weak self] in self?.recordShortcut() }
            model.changeLogin = { Self.toggleLaunchAtLogin() }
            model.clearHistory = { [weak self] kind in self?.confirmClearHistory(kind: kind) }
            model.reopenForLanguage = { [weak self] in
                guard let self, self.flushPreviewEdits(), self.libraryController?.flush() ?? true else { return }
                do { try LanguagePreferences.reopen() } catch { self.line.notice = L("The app could not reopen. Quit and open it to apply the language.") }
            }
            settingsController = SettingsWindowController(model: model)
            settingsController?.onBeforeMouseKeyFocus = { [weak self] in self?.capturePasteTarget() }
        }
        if isRevealed { setRevealed(false, restoreApplication: false) }
        settingsController?.present()
    }
    private func showStartupFailure() {
        guard let startupError else { return }
        let alert = NSAlert(); alert.messageText = startupError
        alert.addButton(withTitle: L("Close")); alert.addButton(withTitle: L("Open data folder"))
        if alert.runModal() == .alertSecondButtonReturn { NSWorkspace.shared.open(Inbox.folder) }
    }
    private func setTextCapture(_ on: Bool) { TextClipboardWatcher.isEnabled = on; refreshTextSources(); updateStatusIcon() }
    private func setLinkCapture(_ on: Bool) { LinkHistory.isEnabled = on; refreshTextSources(); updateStatusIcon() }
    private func refreshTextSources() {
        textWatcher.skipCurrent()
        if TextClipboardWatcher.isEnabled || LinkHistory.isEnabled { textWatcher.start() } else { textWatcher.stop() }
    }
    func receiveCopiedText(_ text: String) { _ = line.texts.add(text) }
    func showLibrary() {
        guard let store = line.library, flushPreviewEdits() else { return }
        capturePasteTarget()
        if libraryController == nil {
            let controller = LibraryWindowController(store: store, line: line, copyPasteboard: isolatedCopyBoard)
            controller.onSettings = { [weak self] in self?.showSettings() }
            controller.onBeforeMouseKeyFocus = { [weak self] in self?.capturePasteTarget() }
            controller.onBeforePreviewMouseKeyFocus = { [weak self] in self?.capturePasteTarget() }
            controller.onRefreshLink = { [weak self] in self?.metadataService?.request([$0], force: true) }
            controller.model.onVisibleLinks = { [weak self] in self?.metadataService?.request($0) }
            controller.model.onPasteRequested = { [weak self] in self?.pasteItems($0) }
            controller.model.onImageTextCopyRequested = { [weak self] in self?.copyImageText($0) }
            controller.model.onCommandsRequested = { [weak self] in self?.showCommands() }
            controller.model.onProtectedCopy = { [weak self] in self?.copyProtected($0, closesPanel: false) }
            controller.model.onProtectedPreview = { [weak self] in self?.showProtected($0) }
            libraryController = controller
        }
        closePreview(); if isRevealed { setRevealed(false, restoreApplication: false) }
        libraryController?.present()
    }
    private func recordContextShortcut(_ action: KeyboardAction) {
        shortcutRecorder?.window.close()
        let recorder = ShortcutRecorder(allowPlain: true); shortcutRecorder = recorder
        recorder.onRestoreFailure = { [weak self] in self?.reportShortcutRestoreFailure() }
        recorder.window.title = action.title
        recorder.onFinish = { [weak self] value in
            guard let self else { return }; self.shortcutRecorder = nil
            if let value {
                do { try self.line.keyboardBindings.set([value], for: action); self.line.notice = nil }
                catch { self.line.notice = error.localizedDescription }
            }
            self.line.objectWillChange.send(); self.settingsController?.model.refresh()
        }
        recorder.show()
    }

    private func confirmClearHistory(kind: LibraryKind? = nil) {
        guard flushPreviewEdits(), libraryController?.flush() ?? true, let store = line.library else { return }
        let snapshot: UnsavedHistorySnapshot
        do { snapshot = try store.unsavedHistorySnapshot(kind: kind) }
        catch { NSAlert(error: error).runModal(); return }
        let alert = NSAlert()
        alert.messageText = L("Clear unsaved copies?")
        alert.informativeText = String(format: L("%d unsaved copies will move to recoverable Library Trash. Pinned items, saved items, folders, tags and original files are kept."), snapshot.ids.count)
        alert.addButton(withTitle: L("Move to Trash"))
        alert.addButton(withTitle: L("Cancel"))
        alert.buttons.first?.isEnabled = !snapshot.ids.isEmpty
        if alert.runModal() == .alertFirstButtonReturn {
            do {
                try store.clearUnsavedHistory(snapshot)
                refreshPreview()
                settingsController?.model.refresh()
            } catch { NSAlert(error: error).runModal() }
        }
    }

    static var updatesURL: URL {
        URL(string: "https://github.com/esatakpunar/heybe/releases")!
    }

    func showPanelPreview(_ id: UUID) {
        if protectedID([id]) != nil { showProtected(id); return }
        guard let model = panelModel, let record = try? model.store.item(id),
              flushPreviewEdits(), libraryController?.flush() ?? true else { return }
        if record.kind == .image, record.fileURL.map(isRecordingFile) == true { line.quickLook(id); return }
        capturePasteTarget()
        libraryController?.dismissPreviews()
        guard installPreviewContent(record, session: PanelPreviewSession(model: model, id: id), window: previewWindow) else {
            model.notice = L("File could not be read or safely saved"); return
        }
        showCurrentPreview()
    }

    @discardableResult private func flushPreviewEdits() -> Bool {
        (preview?.flushEdits() ?? true) && (textPreview?.flushEdits() ?? true)
    }
    private func wireImageMarkup(_ image: ImagePreview, id: UUID) {
        guard let store = line.library, let record = try? store.item(id), let source = record.markupSourceURL else { return }
        image.configureMarkup(document: record.imageMarkup ?? ImageMarkupDocument(), sourceURL: source)
        image.onSaveMarkup = { [weak self, weak image, weak store] document in
            guard let self, let image, let store else { return false }
            do {
                let saved = try store.saveImageMarkup(id, document: document)
                if let source = saved.markupSourceURL, let rendered = saved.fileURL { image.updateMarkupSource(source, renderedURL: rendered) }
                if self.editedScreenshotID == id, self.screenshotCardSettings.copiesAutomatically, let rendered = saved.fileURL {
                    _ = self.copyScreenshot(id, url: rendered)
                }
                return true
            } catch { self.line.notice = error.localizedDescription; return false }
        }
    }

    /// Install the next renderer without closing or replacing its native window.
    /// Construction validates the target before retiring the old controller.
    private func installPreviewContent(_ record: LibraryRecord, session: PanelPreviewSession, window: ActionPreviewPanel?) -> Bool {
        let image: ImagePreview?, text: TextPreview?, link: LinkPreview?
        let controls: PreviewControls
        switch record.kind {
        case .image:
            guard let url = record.fileURL, !isRecordingFile(url),
                  let value = ImagePreview(url: url, copyPasteboard: isolatedCopyBoard, keyboardBindings: line.keyboardBindings, window: window) else { return false }
            image = value; text = nil; link = nil; controls = value.controls
            wireImageMarkup(value, id: record.id)
            value.onKey = { [weak self] in self?.handlePreviewKey($0, session: session) ?? false }
            value.onClose = { [weak self] in self?.previewDidClose(session) }
        case .text:
            guard let content = record.text else { return false }
            let value = TextPreview(text: content, copyPasteboard: isolatedCopyBoard, keyboardBindings: line.keyboardBindings, window: window)
            image = nil; text = value; link = nil; controls = value.controls
            value.onSave = { session.saveText($0) }
            value.onKey = { [weak self] in self?.handlePreviewKey($0, session: session) ?? false }
            value.onClose = { [weak self] in self?.previewDidClose(session) }
        case .link:
            let value = LinkPreview(record: record, keyboardBindings: line.keyboardBindings, window: window)
            image = nil; text = nil; link = value; controls = value.controls
            value.onKey = { [weak self] in self?.handlePreviewKey($0, session: session) ?? false }
            value.onClose = { [weak self] in self?.previewDidClose(session) }
        }
        preview?.scroll.endPan()
        preview = image; textPreview = text; linkPreview = link
        emptyPreview = nil
        previewWindow = (image?.window ?? text?.window ?? link?.window) as? ActionPreviewPanel
        previewWindow?.onBeforeMouseKeyFocus = { [weak self] in self?.capturePasteTarget() }
        previewSession = session; previewDisplayedID = record.id
        wirePreviewControls(controls, session: session)
        return true
    }
    private func showCurrentPreview() {
        preview?.show(); textPreview?.show(); linkPreview?.show()
        if emptyPreview != nil { previewWindow?.makeKeyAndOrderFront(nil) }
    }
    private func previewDidClose(_ session: PanelPreviewSession) {
        guard previewSession === session else { return }
        preview = nil; textPreview = nil; linkPreview = nil; previewSession = nil; previewDisplayedID = nil
        emptyPreview = nil; previewWindow = nil; editedScreenshotID = nil
        focusPanel()
    }

    private func wirePreviewControls(_ controls: PreviewControls, session: PanelPreviewSession) {
        controls.onCommands = { [weak self] in self?.showCommands(origin: .panelPreview) }
        controls.update(position: session.position, pinned: session.pinned)
        controls.onMove = { [weak self] in self?.movePreview(session, delta: $0) }
        controls.onCopy = { [weak self] in self?.copyPreview(session) }
        controls.onPin = { [weak self] in self?.pinPreview(session) }
    }
    private func movePreview(_ session: PanelPreviewSession, delta: Int) {
        guard flushPreviewEdits() else { return }
        guard session.move(delta) else { return }
        updatePreview(session)
    }
    private func movePreviewToBoundary(_ session: PanelPreviewSession, last: Bool) {
        guard flushPreviewEdits(), session.moveToBoundary(last: last) else { return }
        updatePreview(session)
    }
    private func movePreviewPage(_ session: PanelPreviewSession, delta: Int) {
        guard flushPreviewEdits(), session.movePage(delta) else { return }
        updatePreview(session)
    }
    @discardableResult private func copyPreview(_ session: PanelPreviewSession) -> Bool {
        guard emptyPreview == nil, session.hasCurrentItem || actionablePreviewID == session.currentID, flushPreviewEdits(),
              preview?.copySelectedText() == true || session.copy() else { return false }
        linkPreview?.flashCopied(); textPreview?.flashCopied()
        if let image = preview {
            let copiedID = session.currentID
            image.controls.position.stringValue = L("Copied")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard self?.previewSession === session, session.currentID == copiedID,
                      image.controls.position.stringValue == L("Copied") else { return }
                image.controls.update(position: session.position, pinned: session.pinned)
            }
        }
        return true
    }
    private func pinPreview(_ session: PanelPreviewSession) {
        guard emptyPreview == nil, session.hasCurrentItem || actionablePreviewID == session.currentID, flushPreviewEdits() else { return }
        session.togglePin { [weak self] in self?.updatePreview(session) }
    }
    private func removePreviewItem(_ session: PanelPreviewSession) {
        guard flushPreviewEdits(), session.removeCurrent() else { return }
        updatePreview(session)
    }
    private func undoPreviewRemoval(_ session: PanelPreviewSession) {
        guard flushPreviewEdits() else { return }
        session.undoRemoval { [weak self] in self?.updatePreview(session) }
    }
    private func showEmptyPreview(_ session: PanelPreviewSession, unavailable: Bool = false) {
        let message = unavailable ? L("File could not be read or safely saved") : L("No matching items")
        if let emptyPreview { emptyPreview.message.stringValue = message; return }
        guard let window = previewWindow else { return }
        let empty = EmptyShelfPreview(window: window, keyboardBindings: line.keyboardBindings, message: message)
        empty.onKey = { [weak self] in self?.handlePreviewKey($0, session: session) ?? false }
        empty.onUndo = { [weak self] in self?.undoPreviewRemoval(session) }
        empty.onClose = { [weak self] in self?.previewDidClose(session) }
        preview?.scroll.endPan()
        preview = nil; textPreview = nil; linkPreview = nil; previewDisplayedID = nil; emptyPreview = empty
        showCurrentPreview()
    }
    private var openPanel: NSWindow? { isRevealed ? quickPanel : nil }
    private func showPinFolderPicker(_ ids: [UUID]) {
        guard flushPreviewEdits(), let store = line.library, !ids.isEmpty else { return }
        capturePasteTarget()
        if let pinFolderPicker { pinFolderPicker.window.makeKeyAndOrderFront(nil); return }
        do {
            let parent = textPreview?.window ?? linkPreview?.window ?? preview?.window ?? openPanel
            let picker = try PinFolderPicker(store: store, ids: ids); pinFolderPicker = picker
            picker.window.onBeforeMouseKeyFocus = { [weak self] in self?.capturePasteTarget() }
            let returnFocus = focusReturn(to: parent)
            picker.onClose = { [weak self] in
                guard let self else { return }; self.pinFolderPicker = nil
                self.refreshPreview()
                returnFocus()
            }
            picker.show(relativeTo: parent)
        } catch { line.notice = error.localizedDescription }
    }
    /// After a change made outside the preview, once the list shows it.
    func refreshPreview() {
        guard let session = previewSession, let model = panelModel else { return }
        model.whenSettled { [weak self] in
            guard let self, self.previewSession === session else { return }
            session.keepOrAdvance(); self.updatePreview(session)
        }
    }
    private func updatePreview(_ session: PanelPreviewSession) {
        guard previewSession === session else { return }
        guard session.isPresentable, let record = session.record, !record.isProtected else { showEmptyPreview(session); return }
        let hasRenderer = switch record.kind { case .image: preview != nil; case .text: textPreview != nil; case .link: linkPreview != nil }
        guard hasRenderer else {
            if installPreviewContent(record, session: session, window: previewWindow) { showCurrentPreview() }
            else { showEmptyPreview(session, unavailable: true) }
            return
        }
        let changed = previewDisplayedID != record.id
        switch record.kind {
        case .text:
            // Pinning the current note keeps the editor and its caret intact.
            if changed { textPreview?.replaceText(record.text ?? "") }
            textPreview?.controls.update(position: session.position, pinned: record.favorite)
        case .link:
            linkPreview?.replace(record); linkPreview?.controls.update(position: session.position, pinned: record.favorite)
        case .image:
            // Moving a favorite to managed storage keeps the current zoom and pan.
            if changed {
                guard let url = record.fileURL, let preview, preview.replaceImage(url: url) else { showEmptyPreview(session, unavailable: true); return }
                wireImageMarkup(preview, id: record.id)
            }
            if let base = record.markupSourceURL, let rendered = record.fileURL { preview?.updateMarkupSource(base, renderedURL: rendered) }
            preview?.controls.update(position: session.position, pinned: record.favorite)
        }
        previewDisplayedID = record.id
    }
    private func closePreview() { if flushPreviewEdits() { previewWindow?.close() } }
    /// Editing can remove a note from the search results while its saved
    /// content remains in this preview. Actions use the displayed live record.
    private var actionablePreviewID: UUID? {
        guard emptyPreview == nil, let session = previewSession,
              previewDisplayedID == session.currentID,
              let record = try? line.library?.item(session.currentID), record.deletedAt == nil else { return nil }
        return record.id
    }
    private func handlePreviewKey(_ event: NSEvent, session: PanelPreviewSession) -> Bool {
        let context: KeyboardContext = textPreview != nil ? .textPreview : linkPreview != nil ? .linkPreview : .imagePreview
        // ⌘E works here as in the panel, so it never has to be tried twice.
        if QuickPanelKey.command(for: event, state: .init(queryIsEmpty: true, hasTextSelection: false, isComposing: false)) == .edit {
            preview?.toggleMarkup(); textPreview?.beginEditing(); return true
        }
        guard let action = line.keyboardBindings.action(for: event, in: context) else { return false }
        switch action {
        case .paste:
            guard let id = actionablePreviewID else { return true }
            if let text = preview?.textSelection.selectedText, let store = line.library {
                paste(ClipboardTransfer.textItems([text]), of: [id], store: store)
            } else { pasteItems([id]) }
        case .finishEditing:
            if line.keyboardBindings.matches(.paste, event: event), let id = actionablePreviewID { pasteItems([id]) }
            else { return false }
        case .copyImageText: if let id = actionablePreviewID, preview != nil { copyImageText(id) }
        case .commandPalette: showCommands(origin: .panelPreview)
        case .tag: if let id = actionablePreviewID { showTagPicker([id]) }
        case .removeFromLine: removePreviewItem(session)
        case .undoRemoveFromLine: undoPreviewRemoval(session)
        case .copy:
            if copyPreview(session), (event.keyCode == 36 || event.keyCode == 76),
               event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
                dismissAfterCopy()
            }
        case .pin: pinPreview(session)
        case .pinToFolder: if let id = actionablePreviewID { showPinFolderPicker([id]) }
        case .nameAndPin: if let id = actionablePreviewID { showNameAndPin(id) }
        case .pinnedOnly:
            guard flushPreviewEdits() else { return true }
            session.toggleFavorites { [weak self] in self?.updatePreview(session) }
        case .previous, .up: movePreview(session, delta: -1)
        case .next, .down: movePreview(session, delta: 1)
        case .first: movePreviewToBoundary(session, last: false)
        case .last: movePreviewToBoundary(session, last: true)
        case .previousPage: movePreviewPage(session, delta: -1)
        case .nextPage: movePreviewPage(session, delta: 1)
        case .open: linkPreview?.openCurrent()
        default: return false
        }
        return true
    }

    /// Shared by every browsing surface before it takes key focus. A floating
    /// panel can own the keyboard while the workspace still names the external
    /// app, so workspace PID/previousApplication cannot identify this boundary.
    func capturePasteTarget() {
        guard pasteFocusHandoffDepth == 0, !isOpeningProtected else { return }
        directPaste.cancel(); isPasting = false
        let ownFocus = ownsKeyboardFocus()
        DirectPasteDiagnostics.log.debug("Capture boundary ownsKeyboard=\(ownFocus)")
        guard !ownFocus else { return }
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApplication = front
        }
        directPaste.captureTarget()
    }

    /// Capture before ordering any window, then keep that exact field through
    /// the synchronous presentation. Web editors can blur before AppKit sets
    /// our keyWindow, so a nested focus request must not recapture that blur.
    /// A later external entry runs outside this scope and captures afresh.
    func withPasteTargetForFocusHandoff(_ present: () -> Void) {
        capturePasteTarget()
        pasteFocusHandoffDepth += 1
        defer { pasteFocusHandoffDepth -= 1 }
        present()
    }
    /// "Search contents" from ⌘K: back to the panel with the cursor in its field.
    private func openPanelSearch() {
        guard flushPreviewEdits(), libraryController?.flush() ?? true else { return }
        withPasteTargetForFocusHandoff {
            closePreview(); libraryController?.dismissForPaste()
            if isRevealed { focusPanel() } else { setRevealed(true) }
        }
    }
    private func showPastePermission() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(url) }
    }
    private func reportActionStatus(_ message: String) {
        if isRevealed { panelModel?.notice = message }
        libraryController?.reportActionStatus(message)
        preview?.controls.position.stringValue = message
        textPreview?.controls.position.stringValue = message
        linkPreview?.controls.position.stringValue = message
    }
    private func reportFailure(_ message: String) { reportActionStatus(message); showNotice(message) }
    private func pasteItems(_ ids: [UUID]) {
        if let id = protectedID(ids) { pasteProtected(id); return }
        guard !ids.isEmpty, let store = line.library, flushPreviewEdits(), libraryController?.flush() ?? true else { return }
        do {
            let records = try store.records(ids)
            guard records.allSatisfy({ $0.deletedAt == nil }) else { return }
            paste(try LibraryTransfer.pasteboardItems(records), of: ids, store: store)
        } catch { reportActionStatus(error.localizedDescription) }
    }
    private func paste(_ items: [NSPasteboardItem], of ids: [UUID], store: LibraryStore, finished: @escaping () -> Void = {}) {
        isPasting = true
        directPaste.paste(items: items, dismiss: { [weak self] in
            self?.dismissBrowsingForPaste()
        }, completion: { [weak self] result in
            finished()
            guard let self else { return }; self.isPasting = false
            switch result {
            case .pasted:
                try? store.markCopied(ids)
                self.reportActionStatus(L("Pasted"))
            case .permissionRequired:
                self.reportActionStatus(L("Accessibility permission is needed to paste into another app."))
                let alert = NSAlert()
                if #available(macOS 27, *) {
                    alert.messageText = L("Allow this app in Privacy & Security → Device Control and Data Access to paste into another app.")
                    alert.addButton(withTitle: L("Open Device Control and Data Access"))
                } else {
                    alert.messageText = L("Accessibility permission is needed to paste into another app.")
                    alert.addButton(withTitle: L("Open Accessibility Settings"))
                }
                alert.addButton(withTitle: L("Cancel"))
                if alert.runModal() == .alertFirstButtonReturn { self.showPastePermission() }
            case .noTarget: self.reportFailure(L("Select a text field in another app, then reopen the panel."))
            case .focusChanged: self.reportFailure(L("The target text field changed. Reopen the panel and try again."))
            case .copyFailed, .pasteFailed: self.reportFailure(L("Could not paste into the target app."))
            }
        })
    }
    private func pasteImageText(_ id: UUID) {
        guard let store = line.library, flushPreviewEdits(), libraryController?.flush() ?? true else { return }
        reportActionStatus(L("Reading image text…"))
        textPasteID = id; var text = ""
        imageTextCopy?.copy(id, write: { text = $0; return true }) { [weak self] result in
            guard let self, self.textPasteID == id else { return }
            self.textPasteID = nil
            if result == .copied { self.paste(ClipboardTransfer.textItems([text]), of: [id], store: store) }
            else { self.reportImageText(result) }
        }
    }
    private func reportImageText(_ result: ImageTextCopy.Outcome) { reportActionStatus(imageTextMessage(result)) }
    private func imageTextMessage(_ result: ImageTextCopy.Outcome) -> String {
        switch result {
        case .copied: L("Image text copied")
        case .noText: L("No text found in image")
        case .unavailable: L("Image text unavailable")
        case .failed: L("Could not copy image text")
        }
    }
    private func dismissAfterCopy() {
        let application = previousApplication
        let hadFocus = quickPanel?.isKeyWindow == true || previewWindow?.isKeyWindow == true
        // Close the panel before its preview: previewDidClose must not focus it
        // again. The saved application returns after both have let go.
        setRevealed(false, restoreApplication: false)
        previewWindow?.close()
        if hadFocus { application?.activate(options: []) }
    }
    func dismissBrowsingForPaste() {
        // The coordinator alone restores its captured destination. The panel's
        // opener may be a different app after own-view handoffs.
        setRevealed(false, restoreApplication: false)
        closePreview(); libraryController?.dismissForPaste()
        commandPalette?.window.close(); pinFolderPicker?.window.close(); tagPicker?.window.close(); nameAndPinPicker?.window.close()
    }
    private func copyImageText(_ id: UUID) {
        guard let record = try? line.library?.item(id), record.kind == .image, record.deletedAt == nil else { return }
        reportActionStatus(L("Reading image text…"))
        textPasteID = nil
        imageTextCopy?.copy(id) { [weak self] in self?.reportImageText($0) }
    }
    private func showTagPicker(_ ids: [UUID]) {
        guard !ids.isEmpty, let store = line.library, flushPreviewEdits() else { return }
        capturePasteTarget()
        if let tagPicker { tagPicker.window.makeKeyAndOrderFront(nil); return }
        do {
            let parent = previewWindow ?? openPanel
            let picker = try TagPicker(store: store, ids: ids); tagPicker = picker
            picker.window.onBeforeMouseKeyFocus = { [weak self] in self?.capturePasteTarget() }
            let returnFocus = focusReturn(to: parent)
            picker.onClose = { [weak self] in
                self?.tagPicker = nil
                self?.refreshPreview()
                returnFocus()
            }
            picker.show(relativeTo: parent)
        } catch { line.notice = error.localizedDescription }
    }
    func showNameAndPin(_ id: UUID) { showNameAndPin([id]) }
    func showNameAndPin(_ ids: [UUID]) {
        guard !ids.isEmpty, let store = line.library, flushPreviewEdits(), libraryController?.flush() ?? true else { return }
        capturePasteTarget()
        if let nameAndPinPicker { nameAndPinPicker.window.makeKeyAndOrderFront(nil); return }
        do {
            let parent = previewWindow ?? openPanel
            let picker = try NameAndPinPicker(store: store, ids: ids); nameAndPinPicker = picker
            picker.window.onBeforeMouseKeyFocus = { [weak self] in self?.capturePasteTarget() }
            if ids.count > 1, previewSession == nil { picker.onAdvance = { [weak self] in self?.panelModel?.focus($0) } }
            let returnFocus = focusReturn(to: parent)
            picker.onClose = { [weak self] in
                guard let self else { return }; self.nameAndPinPicker = nil
                self.refreshPreview()
                returnFocus()
            }
            picker.show(relativeTo: parent)
        } catch { line.notice = error.localizedDescription }
    }
    private struct ActionBarSnapshot {
        let origin: ActionBarCatalog.Origin
        let ids: [UUID]
        let parent: NSWindow?
        let focusedID: UUID?
        let libraryScope: LibraryQuery.Scope?
        var previewID: UUID? { focusedID.flatMap { ids.contains($0) ? $0 : nil } ?? ids.first }
        var singleID: UUID? { ids.count == 1 ? ids.first : nil }
        var inLibrary: Bool { origin == .library || origin == .libraryPreview }
        var inPreview: Bool { origin == .panelPreview || origin == .libraryPreview }
    }

    /// Snapshot the invoking surface before the child panel owns keyboard focus.
    /// Its actions keep these IDs even if a background capture reorders the list.
    func showCommands(origin requestedOrigin: ActionBarCatalog.Origin? = nil) {
        guard flushPreviewEdits(), libraryController?.flush() ?? true else { return }
        capturePasteTarget()
        if let commandPalette { commandPalette.window.makeKeyAndOrderFront(nil); commandPalette.window.makeFirstResponder(commandPalette.searchField); return }
        let settingsKey = settingsController?.window?.isKeyWindow == true
        let libraryPreviewKey = libraryController?.previewWindow?.isKeyWindow == true
        let libraryKey = libraryController?.window?.isKeyWindow == true
        let shelfPreviewKey = previewWindow?.isKeyWindow == true || (previewWindow?.isVisible == true && !settingsKey && !libraryKey && !libraryPreviewKey)
        let inferredOrigin: ActionBarCatalog.Origin = libraryPreviewKey ? .libraryPreview : libraryKey ? .library : shelfPreviewKey ? .panelPreview : settingsKey || !isRevealed ? .application : .panel
        let origin = requestedOrigin ?? inferredOrigin
        let ids: [UUID]
        let parent: NSWindow?
        switch origin {
        case .libraryPreview: ids = libraryController?.previewCurrentID.map { [$0] } ?? []; parent = libraryController?.previewWindow
        case .library: ids = libraryController?.model.actionIDs ?? []; parent = libraryController?.window
        case .panelPreview: ids = actionablePreviewID.map { [$0] } ?? []; parent = previewWindow
        case .panel: ids = panelModel?.actionIDs ?? []; parent = quickPanel
        case .application: ids = []; parent = settingsKey ? settingsController?.window : nil
        }
        let focusedID: UUID?
        switch origin {
        case .libraryPreview: focusedID = libraryController?.previewCurrentID
        case .library: focusedID = libraryController?.model.focusedID
        case .panelPreview: focusedID = actionablePreviewID
        case .panel: focusedID = panelModel?.focusedID
        case .application: focusedID = nil
        }
        let snapshot = ActionBarSnapshot(origin: origin, ids: ids, parent: parent, focusedID: focusedID,
            libraryScope: libraryController?.model.query.scope)
        let entries = ActionBarCatalog.entries(context: actionBarContext(snapshot), bindings: line.keyboardBindings)
        let palette = CommandPalette(commands: entries.map(\.command)) { [weak self] id in
            guard let entry = entries.first(where: { $0.command.id == id }), entry.command.isEnabled else { return }
            self?.performActionBar(entry.action, snapshot: snapshot)
        }
        palette.onSearchContents = { [weak self] in self?.searchContents(from: snapshot) }
        palette.window.onBeforeMouseKeyFocus = { [weak self] in self?.capturePasteTarget() }
        commandPalette = palette
        let returnFocus = focusReturn(to: parent)
        palette.onClose = { [weak self, weak palette] in
            self?.commandPalette = nil
            if palette?.shouldRestoreParentFocus == true { returnFocus() } else { self?.closePanelIfAbandoned() }
        }
        palette.show(relativeTo: parent)
    }

    private func actionBarContext(_ snapshot: ActionBarSnapshot) -> ActionBarCatalog.Context {
        var value = ActionBarCatalog.Context()
        value.origin = snapshot.origin; value.selectedCount = snapshot.ids.count
        let records = (try? line.library?.records(snapshot.ids)) ?? []
        let record = records.count == 1 ? records.first : nil
        value.kind = record?.kind
        value.hasFile = record?.fileURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        value.isProtected = records.contains(where: \.isProtected); value.canProtect = protectedItems?.vault.isAvailable == true
        value.isRecording = record?.fileURL.map(isRecordingFile) ?? false
        value.isDeleted = !records.isEmpty && records.allSatisfy { $0.deletedAt != nil }
        value.allPinned = !records.isEmpty && records.allSatisfy(\.favorite)
        value.hasLatestImage = line.newestID != nil
        value.globalToggleHint = Shortcut.current?.display ?? ""; value.copyLatestHint = line.copyLatestShortcut?.title ?? ""
        value.gifHint = line.captureShortcut(.gif)?.title ?? ""; value.videoHint = line.captureShortcut(.video)?.title ?? ""; value.screenshotHint = line.captureShortcut(.screenshot)?.title ?? ""; value.isScreenRecording = recording.isRecording
        value.canUndoShelfRemoval = line.library?.canUndoShelfRemoval == true
        value.canUndoLibraryTrash = line.library?.canUndoTrash == true
        value.activeFavorites = snapshot.inLibrary ? libraryController?.model.showingPinnedOnly == true : panelModel?.pinnedOnly == true
        value.panelOpen = isRevealed; value.libraryAvailable = line.library != nil
        value.isCapturePaused = capture.pausedUntil != nil; value.canPauseCapture = startupError == nil && (capturesAnything || value.isCapturePaused)
        value.canCheckUpdates = watchesFiles && startupError == nil && appUpdates.isConfigured && !appUpdates.busy
        value.canInstallUpdate = watchesFiles && startupError == nil && appUpdates.availableVersion != nil && !appUpdates.busy
        switch snapshot.origin {
        case .library, .libraryPreview: value.hasItems = libraryController?.model.ids.isEmpty == false
        case .panelPreview: value.hasItems = previewSession?.ids.isEmpty == false
        case .panel: value.hasItems = panelModel?.rows.isEmpty == false
        case .application: break
        }
        let image = snapshot.origin == .libraryPreview ? libraryController?.previewImage : snapshot.origin == .panelPreview ? preview : nil
        value.isMarkupEditing = image?.isMarkupEditing == true
        value.annotationSelected = image?.canvas.selectedID != nil
        value.canUndoMarkup = image?.canvas.canUndo == true; value.canRedoMarkup = image?.canvas.canRedo == true
        value.hasAnnotations = image?.document.elements.isEmpty == false
        value.isTextEditing = snapshot.origin == .libraryPreview ? libraryController?.previewTextIsEditing == true : snapshot.origin == .panelPreview && textPreview?.isEditing == true
        if let id = snapshot.singleID {
            value.inInbox = line.items.contains { $0.id == id } && line.isInInbox(id)
            value.itemFolders = (try? line.library?.collections(for: id)) ?? []
            value.itemTags = (try? line.library?.tags(for: id)) ?? []
        }
        value.collections = (try? line.library?.collections()) ?? []
        value.tags = (try? line.library?.tags()) ?? []
        if let controller = libraryController {
            let model = controller.model
            value.libraryScope = model.query.scope; value.libraryKind = model.query.kind
            value.libraryListMode = model.listMode; value.libraryInspectorVisible = model.inspectorVisible
            value.librarySort = model.query.sort; value.librarySearchMode = model.query.searchMode
            value.libraryDays = model.query.days; value.hasLibraryFilters = model.query.hasFilters
            value.librarySidebarVisible = controller.splitController.splitViewItems.first?.isCollapsed == false
        }
        return value
    }

    private func searchContents(from snapshot: ActionBarSnapshot) {
        if snapshot.inLibrary {
            guard libraryController?.flush() ?? true else { return }
            actionBarLibrary(from: snapshot)?.model.onSearchFocus?()
        } else { openPanelSearch() }
    }

    private func performActionBar(_ action: ActionBarAction, snapshot: ActionBarSnapshot) {
        guard flushPreviewEdits(), libraryController?.flush() ?? true else { return }
        if snapshot.origin == .panel, let shortcut = Self.taught(action) { teach(shortcut) }
        switch action {
        case let .keyboard(action): performActionBarKeyboard(action, snapshot: snapshot)
        case let .menu(action): performActionBarMenu(action, snapshot: snapshot)
        case let .openFolder(id):
            actionBarLibrary(from: snapshot)?.model.changeScope(.collection(id))
        case let .openTag(id):
            actionBarLibrary(from: snapshot)?.model.changeScope(.tag(id))
        case let .assignFolder(folder), let .moveToFolder(folder):
            var source: UUID?
            if case .moveToFolder = action, case let .collection(id) = snapshot.libraryScope { source = id }
            do { try line.library?.assign(snapshot.ids, to: folder, movingFrom: source) } catch { reportActionStatus(error.localizedDescription) }
        case let .unassignFolder(folder):
            guard let id = snapshot.singleID else { return }
            do { try line.library?.unassign(id, from: folder) } catch { reportActionStatus(error.localizedDescription) }
        case let .removeItemTag(tag):
            guard let id = snapshot.singleID else { return }
            do { try line.library?.removeTag(tag, from: id) } catch { reportActionStatus(error.localizedDescription) }
        }
    }

    private func showActionBarPreview(_ snapshot: ActionBarSnapshot) {
        guard let id = snapshot.previewID else { return }
        if snapshot.inLibrary { libraryController?.model.onPreview?(id); return }
        showPanelPreview(id)
    }

    private func performActionBarKeyboard(_ action: KeyboardAction, snapshot: ActionBarSnapshot) {
        switch action {
        case .searchShelf: searchContents(from: snapshot)
        case .search: actionBarLibrary(from: snapshot)?.model.onSearchFocus?()
        case .library: showLibrary()
        case .paste: pasteItems(snapshot.ids)
        case .copy:
            if let id = protectedID(snapshot.ids) { copyProtected(id, closesPanel: false); return }
            do {
                guard let store = line.library, !snapshot.ids.isEmpty else { return }
                let items = try LibraryTransfer.pasteboardItems(store.records(snapshot.ids))
                if ClipboardTransfer.write(items, to: isolatedCopyBoard ?? .general) { try store.markCopied(snapshot.ids); reportActionStatus(L("Copied")); textPreview?.flashCopied(); linkPreview?.flashCopied() }
            } catch { reportActionStatus(error.localizedDescription) }
        case .preview: showActionBarPreview(snapshot)
        case .pin:
            do { try line.library?.toggleFavorite(snapshot.ids); refreshPreview() }
            catch { reportActionStatus(error.localizedDescription) }
        case .pinToFolder:
            if snapshot.inLibrary { libraryController?.model.onPinToFolderRequested?(snapshot.ids) } else { showPinFolderPicker(snapshot.ids) }
        case .nameAndPin:
            if snapshot.inLibrary { libraryController?.nameAndPin(snapshot.ids) } else { showNameAndPin(snapshot.ids) }
        case .tag:
            if snapshot.inLibrary { libraryController?.promptTag(ids: snapshot.ids) } else { showTagPicker(snapshot.ids) }
        case .copyImageText: if let id = snapshot.singleID { copyImageText(id) }
        case .pasteImageText: if let id = snapshot.singleID { pasteImageText(id) }
        case .pinnedOnly:
            if snapshot.inLibrary { libraryController?.model.togglePinnedOnly() }
            else if snapshot.origin == .panelPreview, let session = previewSession { session.toggleFavorites { [weak self] in self?.updatePreview(session) } }
            else { panelModel?.togglePinnedOnly() }
        case .open:
            if let id = snapshot.singleID, let record = try? line.library?.item(id), let url = record.linkURL { ExternalOpen.openWebURL(url) }
        case .editText, .finishEditing, .cropImage, .markup, .markupSelect, .markupPen, .markupMarker, .markupRectangle, .markupEllipse, .markupArrow, .markupLine, .markupText, .markupPixelate:
            if snapshot.inLibrary { _ = libraryController?.performPreviewAction(action, id: snapshot.singleID) }
            else {
                if !snapshot.inPreview { showActionBarPreview(snapshot) }
                if action == .editText { textPreview?.beginEditing() }
                else if action == .finishEditing { _ = textPreview?.finishEditing() }
                else { _ = preview?.perform(action) }
            }
        case .allTypes, .images, .texts, .links:
            _ = actionBarLibrary(from: snapshot)?.model.perform(action)
        case .focusNextPane, .focusPreviousPane, .undoTrash, .newNote, .newFolder:
            _ = actionBarLibrary(from: snapshot)?.model.perform(action)
        case .export: exportActionBarItems(snapshot)
        case .trash: trashActionBarItems(snapshot)
        case .removeFromLine:
            if snapshot.origin == .panelPreview, let session = previewSession { removePreviewItem(session) }
            else { panelModel?.removeFromList(snapshot.ids) }
        case .undoRemoveFromLine:
            if snapshot.origin == .panelPreview, let session = previewSession { undoPreviewRemoval(session) }
            else { panelModel?.undoRemoval() }
        case .close:
            if snapshot.origin == .libraryPreview { libraryController?.dismissPreviews() }
            else if snapshot.origin == .library { libraryController?.window?.performClose(nil) }
            else if snapshot.origin == .panelPreview { closePreview() }
            else if snapshot.origin == .panel { setRevealed(false) }
            else { snapshot.parent?.performClose(nil) }
        case .previous, .next, .up, .down, .first, .last, .previousPage, .nextPage,
             .extendPrevious, .extendNext, .extendUp, .extendDown, .selectAll:
            if snapshot.origin == .libraryPreview { _ = libraryController?.performPreviewNavigation(action) }
            else if snapshot.origin == .library { _ = libraryController?.model.perform(action) }
            else if snapshot.origin == .panelPreview, let session = previewSession {
                switch action {
                case .previous, .up: movePreview(session, delta: -1)
                case .next, .down: movePreview(session, delta: 1)
                case .first, .last: movePreviewToBoundary(session, last: action == .last)
                case .previousPage, .nextPage: movePreviewPage(session, delta: action == .previousPage ? -1 : 1)
                default: break
                }
            } else if let model = panelModel {
                switch action {
                case .up: model.move(-1)
                case .down: model.move(1)
                case .extendUp: model.move(-1, extending: true)
                case .extendDown: model.move(1, extending: true)
                case .first, .last: model.moveToBoundary(last: action == .last)
                default: break
                }
            }
        case .commandPalette: break
        }
    }

    private func actionBarLibrary(from snapshot: ActionBarSnapshot) -> LibraryWindowController? {
        if snapshot.inLibrary, let controller = libraryController, controller.window?.isVisible == true {
            controller.dismissPreviews(); controller.window?.makeKeyAndOrderFront(nil)
            return controller
        }
        showLibrary(); libraryController?.dismissPreviews()
        return libraryController
    }

    private func performActionBarMenu(_ action: ActionBarMenuAction, snapshot: ActionBarSnapshot) {
        // Library commands deliberately open its normal window, then use the
        // same model/controller operations as the native menus and toolbar.
        func library() -> LibraryWindowController? { actionBarLibrary(from: snapshot) }
        func markup(_ command: ImageMarkupCommand) {
            if snapshot.inLibrary { _ = libraryController?.performMarkupCommand(command, id: snapshot.singleID) }
            else { if !snapshot.inPreview { showActionBarPreview(snapshot) }; _ = preview?.performMarkupCommand(command) }
        }
        switch action {
        case .settings: showSettings()
        case .clearUnsavedHistory: confirmClearHistory()
        case .settingsGeneral, .settingsHistory, .settingsSources, .settingsShortcuts, .settingsAbout:
            showSettings()
            settingsController?.model.section = action == .settingsGeneral ? .general : action == .settingsHistory ? .history : action == .settingsSources ? .sources : action == .settingsShortcuts ? .shortcuts : .about
        case .editDetails:
            guard let id = snapshot.singleID else { return }
            library()?.revealItemDetails(id)
        case .hideContent: if let id = snapshot.singleID { hideContent(id) }
        case .stopHiding:
            if let id = snapshot.singleID { withProtected { [weak self] in try await $0.stopHiding(id); self?.reportActionStatus(L("The content is no longer protected.")); self?.focusPanel() } }
        case .newNote: library()?.model.newNote()
        case .newFolder: library()?.createFolder()
        case .newSubfolder:
            if let controller = library(), case let .collection(id) = snapshot.libraryScope { controller.createFolder(parent: id) }
        case .renameFolder, .removeFolder:
            if let controller = library(), case let .collection(id) = snapshot.libraryScope, let folder = controller.model.collections.first(where: { $0.id == id }) {
                if action == .renameFolder { controller.renameFolder(folder) } else { controller.removeFolder(folder) }
            }
        case .renameTag, .removeTag:
            if let controller = library(), case let .tag(id) = snapshot.libraryScope, let tag = controller.model.tags.first(where: { $0.id == id }) {
                if action == .renameTag { controller.renameTag(tag) } else { controller.removeTag(tag) }
            }
        case .retain, .restore:
            if action == .restore, snapshot.origin == .library, let model = libraryController?.model { model.restore(snapshot.ids) }
            else {
                do { if action == .retain { try line.library?.retain(snapshot.ids) } else { try line.library?.restore(snapshot.ids) } }
                catch { reportActionStatus(error.localizedDescription) }
            }
        case .deletePermanently: if snapshot.inLibrary { libraryController?.confirmDeletePermanently(ids: snapshot.ids) }
        case .emptyTrash: if snapshot.inLibrary { libraryController?.confirmEmptyTrash() }
        case .scopeSaved: library()?.model.changeScope(.saved)
        case .scopeFavorites: library()?.model.changeScope(.favorites)
        case .scopeUnorganized: library()?.model.changeScope(.unorganized)
        case .scopeRecent: library()?.model.changeScope(.recent)
        case .scopeTrash: library()?.model.changeScope(.trash)
        case .grid, .list: library()?.model.listMode = action == .list
        case .toggleSidebar: library()?.splitController.toggleSidebar(nil)
        case .toggleInspector: library()?.model.inspectorVisible.toggle()
        case .toggleFullscreen: library()?.toggleFullscreen()
        case .filters: library()?.toolbarController.presentFilters(relativeTo: nil)
        case .clearFilters: library()?.model.clearFilters()
        case .sortNewest: library()?.model.setSort(.newest)
        case .sortOldest: library()?.model.setSort(.oldest)
        case .sortTitle: library()?.model.setSort(.title)
        case .sortTitleDescending: library()?.model.setSort(.titleDescending)
        case .sortCopied: library()?.model.setSort(.copied)
        case .sortRelevance: library()?.model.setSort(.relevance)
        case .searchAll: library()?.model.setSearchMode(.all)
        case .searchText: library()?.model.setSearchMode(.text)
        case .searchVisual: library()?.model.setSearchMode(.visual)
        case .daysAny: library()?.model.setDays(nil)
        case .days7: library()?.model.setDays(7)
        case .days30: library()?.model.setDays(30)
        case .refreshLink: metadataService?.request(snapshot.ids, force: true)
        case .openFile, .quickLook, .revealFile:
            guard let id = snapshot.singleID, let record = try? line.library?.item(id), let url = record.fileURL else { return }
            if action == .openFile { ExternalOpen.openMediaFile(url) }
            else if action == .quickLook { QuickLook.shared.show([url], at: 0) }
            else { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        case .saveToDesktop: if let id = snapshot.singleID { line.saveToDesktop(id) }
        case .trimVideo:
            guard let id = snapshot.singleID, let store = line.library, let url = (try? store.item(id))?.fileURL else { return }
            Trim.shared.edit(id, store: store, size: makeThumbnail(url, maxPixels: 720)?.size ?? NSSize(width: 720, height: 450))
        case .copyGIF: if let id = snapshot.singleID { copyGIF(id) { [weak self] in self?.reportActionStatus($0) } }
        case .recordGIF: toggleCapture(.gif)
        case .recordVideo: toggleCapture(.video)
        case .takeScreenshot: toggleScreenshot()
        case .resetZoom: markup(.resetZoom)
        case .markupUndo: markup(.undo)
        case .markupRedo: markup(.redo)
        case .markupDelete: markup(.deleteSelected)
        case .markupClear: markup(.clear)
        case .markupSave: markup(.save)
        case .markupFinish: markup(.finishEditing)
        case .markupStyles: markup(.styles)
        case .toggleLine: toggle()
        case .shortcutList: showShortcutList()
        case .copyLatestImage: copyLatest()
        case .openScreenshotsFolder: NSWorkspace.shared.open(watcher?.folder ?? line.historyFiles.inbox)
        case .pauseCapture: capture.togglePause()
        case .checkUpdates: showUpdateSettings(); appUpdates.manualCheck()
        case .installUpdate:
            guard let build = appUpdates.availableBuild else { return }
            showUpdateSettings(); appUpdates.installAvailableUpdate(expectedBuild: build)
        case .upstreamReleases: NSWorkspace.shared.open(Self.updatesURL)
        case .quit: NSApp.terminate(nil)
        }
    }

    private func exportActionBarItems(_ snapshot: ActionBarSnapshot) {
        if snapshot.inLibrary { libraryController?.exportSelection(ids: snapshot.ids); return }
        guard let store = line.library, !snapshot.ids.isEmpty else { return }
        operationBusy = true; defer { operationBusy = false; if previewWindow == nil { focusPanel() } }
        let chooser = NSOpenPanel(); chooser.canChooseDirectories = true; chooser.canChooseFiles = false
        chooser.allowsMultipleSelection = false; chooser.prompt = L("Export copies")
        guard chooser.runModal() == .OK, let folder = chooser.url else { return }
        do {
            let result = try store.files.export(LibraryTransfer.exportSources(store.records(snapshot.ids), store: store), to: folder)
            reportActionStatus(String(format: L("Exported %d · failed %d"), result.copies.count, result.failed.count))
        } catch { reportActionStatus(error.localizedDescription) }
    }

    private func trashActionBarItems(_ snapshot: ActionBarSnapshot) {
        if snapshot.inLibrary { libraryController?.confirmTrash(ids: snapshot.ids); return }
        guard let store = line.library, !snapshot.ids.isEmpty else { return }
        operationBusy = true; defer { operationBusy = false; if previewWindow == nil { focusPanel() } }
        let alert = NSAlert(); alert.messageText = String(format: L("Move %d items to recoverable Trash?"), snapshot.ids.count)
        alert.informativeText = L("You can restore them from Library → Trash. Original files stay in place.")
        alert.addButton(withTitle: L("Move to Trash")); alert.addButton(withTitle: L("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do { try store.trash(snapshot.ids); refreshPreview() }
        catch { reportActionStatus(error.localizedDescription) }
    }
    private func copyLatest() { if let id = line.newestID { line.copy(id) } }
    private func registerLibraryShortcut(_ value: KeyShortcut?, persist: Bool = true) {
        defer { clearResolvedShortcutWarning() }
        guard value != nil else { libraryHotKey?.invalidate(); libraryHotKey = nil; if persist { line.saveLibraryShortcut(nil) }; return }
        guard let value, value.isValid else { return }
        if libraryHotKey?.isRegistered == true && value == line.libraryShortcut { return }
        let replacement = HotKey(keyCode: value.keyCode, modifiers: value.modifiers) { [weak self] in self?.showLibrary() }
        guard replacement.isRegistered else {
            if persist { let alert = NSAlert(); alert.messageText = L("Shortcut unavailable; the previous shortcut is kept"); alert.runModal() }
            return
        }
        libraryHotKey?.invalidate(); libraryHotKey = replacement; if persist { line.saveLibraryShortcut(value) }
    }
    private func recordLibraryShortcut() {
        shortcutRecorder?.window.close(); let recorder = ShortcutRecorder(); shortcutRecorder = recorder
        recorder.onRestoreFailure = { [weak self] in self?.reportShortcutRestoreFailure() }
        recorder.onFinish = { [weak self] value in self?.shortcutRecorder = nil; if let value { self?.registerLibraryShortcut(value) }; self?.settingsController?.model.refresh() }
        recorder.show()
    }

    /// Register the replacement before dropping the old key or changing preferences.
    /// A shortcut occupied by another app cannot silently disable the saved one.
    private func registerCopyShortcut(_ value: KeyShortcut?, persist: Bool = true) {
        defer { clearResolvedShortcutWarning() }
        if value == nil {
            copyHotKey?.invalidate(); copyHotKey = nil
            if persist { line.saveCopyLatestShortcut(nil) }
            return
        }
        guard let value, value.isValid else { return }
        if copyHotKey?.isRegistered == true && value == line.copyLatestShortcut { return }
        let replacement = HotKey(keyCode: value.keyCode, modifiers: value.modifiers) { [weak self] in self?.copyLatest() }
        guard replacement.isRegistered else {
            line.notice = L("Shortcut unavailable; the previous shortcut is kept")
            if persist {
                let alert = NSAlert(); alert.messageText = L("Shortcut unavailable; the previous shortcut is kept")
                alert.runModal()
            }
            return
        }
        copyHotKey?.invalidate(); copyHotKey = replacement
        if persist { line.saveCopyLatestShortcut(value) }
    }

    private func recordShortcut() {
        shortcutRecorder?.window.close()
        let recorder = ShortcutRecorder(); shortcutRecorder = recorder
        recorder.onRestoreFailure = { [weak self] in self?.reportShortcutRestoreFailure() }
        recorder.onFinish = { [weak self] value in
            self?.shortcutRecorder = nil
            if let value { self?.registerCopyShortcut(value) }
            self?.settingsController?.model.refresh()
        }
        recorder.show()
    }

    private static func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = L("Could not change the login setting")
            alert.informativeText = L("Move Heybe to the Applications folder and try again.")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    // MARK: Quick Look

    /// With no window of ours in front, Quick Look finds its controller here.
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        QuickLook.shared.take(panel)
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        QuickLook.shared.release(panel)
        DispatchQueue.main.async { [weak self] in if self?.previewWindow == nil { self?.focusPanel() } }
    }

}
