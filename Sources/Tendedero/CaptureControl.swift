import AppKit

/// A clipboard watcher whose unread copy can be taken in or passed over.
@MainActor
protocol PendingCapture: AnyObject {
    func check()
    func skipCurrent()
}
extension ClipboardWatcher: PendingCapture {}
extension TextClipboardWatcher: PendingCapture {}

/// Decides whether a new copy may be saved: not while capture is paused, and not
/// from an app the user excluded. macOS does not say which app wrote to the
/// clipboard, so a copy belongs to the app that was in front when it was made.
@MainActor
final class CaptureControl: ObservableObject {
    static let pauseLength: TimeInterval = 3600
    private static let excludedKey = "captureExcludedApps", pausedKey = "capturePausedUntil"

    @Published private(set) var excludedApps: [String]
    @Published private(set) var pausedUntil: Date?
    private let defaults: UserDefaults
    private let now: () -> Date
    private var frontmostApp: String?
    private var watchers: [any PendingCapture] = []
    private var timer: Timer?

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults; self.now = now
        excludedApps = defaults.stringArray(forKey: Self.excludedKey) ?? []
        pausedUntil = defaults.object(forKey: Self.pausedKey) as? Date
        endPauseIfDue()
        if pausedUntil != nil { startTimer() }
    }

    var allowsCapture: Bool {
        pausedUntil == nil && !(frontmostApp.map(excludedApps.contains) ?? false)
    }

    func connect(_ watchers: [any PendingCapture]) { self.watchers = watchers }

    /// Watchers poll, so a copy may still be unread when the app in front changes.
    /// It is handled first, while it still belongs to the app being left.
    func applicationActivated(_ bundleIdentifier: String?) {
        watchers.forEach { $0.check() }
        frontmostApp = bundleIdentifier
    }

    func exclude(_ bundleIdentifiers: [String]) {
        for app in bundleIdentifiers where !excludedApps.contains(app) { excludedApps.append(app) }
        defaults.set(excludedApps, forKey: Self.excludedKey)
    }
    func include(_ bundleIdentifier: String) {
        excludedApps.removeAll { $0 == bundleIdentifier }
        defaults.set(excludedApps, forKey: Self.excludedKey)
    }

    func pause() {
        watchers.forEach { $0.check() }
        setPause(until: now().addingTimeInterval(Self.pauseLength))
        startTimer()
    }
    private func setPause(until end: Date) { pausedUntil = end; defaults.set(end, forKey: Self.pausedKey) }
    /// Starts with the next copy; what was copied during the pause stays out.
    func resume() {
        watchers.forEach { $0.skipCurrent() }
        timer?.invalidate(); timer = nil
        pausedUntil = nil; defaults.removeObject(forKey: Self.pausedKey)
    }
    func togglePause() { if pausedUntil == nil { pause() } else { resume() } }
    var pauseDescription: String? {
        pausedUntil.map { String(format: L("Paused until %@"), $0.formatted(date: .omitted, time: .shortened)) }
    }
    func endPauseIfDue() {
        guard let pausedUntil else { return }
        let longest = now().addingTimeInterval(Self.pauseLength)
        if now() >= pausedUntil { resume() }
        // A clock that was set back must not stretch the pause.
        else if pausedUntil > longest { setPause(until: longest) }
    }

    /// Compares with the clock every few seconds: one hour-long timer would stand
    /// still while the Mac sleeps.
    private func startTimer() {
        timer?.invalidate()
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.endPauseIfDue() }
        }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common); self.timer = timer
    }
}
