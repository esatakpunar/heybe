import Foundation

/// Saved update preferences, and when showing the updates page checks again.
/// Sparkle owns the periodic schedule.
enum AutomaticUpdateSchedule {
    static let preferenceKey = "automaticAppUpdateChecksEnabled"
    static let lastAttemptKey = "automaticAppUpdateLastAttempt"
    static let lastSuccessfulCheckKey = "appUpdateLastSuccessfulCheck"
    static let refreshInterval: TimeInterval = 60

    static func shouldRefreshWhenShown(now: Date, lastAttempt: Date?) -> Bool {
        guard let lastAttempt, lastAttempt.timeIntervalSince1970.isFinite else { return true }
        let elapsed = now.timeIntervalSince(lastAttempt)
        // A backwards clock adjustment must not preserve an old "up to date"
        // result until the clock catches up. A new attempt resets this baseline.
        return elapsed < 0 || elapsed >= refreshInterval
    }
}
