import AppKit
import Combine

/// Keeps Settings, the menus and notifications on one update state. Sparkle does
/// the work through `SparkleUpdateDriver`; a build without Heybe's signed update
/// channel has no driver, makes no request and stays unconfigured.
@MainActor
final class AppUpdateController: ObservableObject {
    @Published private(set) var status = L("Check for updates…")
    @Published private(set) var error: String?
    @Published private(set) var busy = false
    @Published private(set) var automaticChecksEnabled = false
    @Published private(set) var lastSuccessfulCheck: Date?
    @Published private(set) var availableVersion: String?
    @Published private(set) var availableBuild: Int?
    var canQuit: () -> Bool = { true }
    var onUpdateAvailable: ((String, Int) -> Void)?
    #if canImport(Sparkle)
    private let driver: SparkleUpdateDriver?
    private var observation: AnyCancellable?
    #endif

    init(enabled: Bool = true, defaults: UserDefaults = .standard, info: [String: Any] = Bundle.main.infoDictionary ?? [:]) {
        #if canImport(Sparkle)
        driver = SparkleUpdateDriver(enabled: enabled, defaults: defaults, info: info)
        guard let driver else { return }
        driver.canQuit = { [weak self] in self?.canQuit() ?? false }
        driver.onAvailable = { [weak self] version, build in self?.onUpdateAvailable?(version, build) }
        observe(driver.states)
        #endif
    }

    var isConfigured: Bool {
        #if canImport(Sparkle)
        driver != nil
        #else
        false
        #endif
    }
    var releaseNotesURL: URL { URL(string: "https://github.com/\(PublicUpdateChannel.repository)/releases")! }

    #if canImport(Sparkle)
    /// Do not defer a will-change read to the default run-loop mode: Sparkle's
    /// native alerts may keep that mode inactive while the check has finished.
    func observe(_ states: AnyPublisher<SparkleUpdateDriver.State, Never>) {
        observation = states.sink { [weak self] state in self?.apply(state) }
    }
    private func apply(_ state: SparkleUpdateDriver.State) {
        status = state.status; error = state.error; busy = state.busy
        availableVersion = state.availableVersion; availableBuild = state.availableBuild
        automaticChecksEnabled = state.automaticChecksEnabled
        lastSuccessfulCheck = state.lastSuccessfulCheck
    }
    private func perform(_ action: (SparkleUpdateDriver) -> Void) {
        guard let driver else { return }
        action(driver); apply(driver.state)
    }
    func setAutomaticChecksEnabled(_ value: Bool) { perform { $0.setAutomaticChecksEnabled(value) } }
    /// Safe to call repeatedly.
    func startAutomaticChecks() { perform { $0.start() } }
    func stopAutomaticChecks() { driver?.stop() }
    func manualCheck() { perform { $0.manualCheck() } }
    /// After the Mac wakes, and when Settings shows the updates page.
    func refresh() { driver?.refreshWhenShown() }
    /// A notification or menu item names the build it offered. If that build is no
    /// longer the available one, this checks again instead of installing another.
    func installAvailableUpdate(expectedBuild: Int) { perform { $0.installAvailableUpdate(expectedBuild: expectedBuild) } }
    #else
    func setAutomaticChecksEnabled(_ value: Bool) {}
    func startAutomaticChecks() {}
    func stopAutomaticChecks() {}
    func manualCheck() {}
    func refresh() {}
    func installAvailableUpdate(expectedBuild: Int) {}
    #endif
}
