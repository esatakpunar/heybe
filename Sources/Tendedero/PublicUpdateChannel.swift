import Foundation

/// Heybe's own anonymous channel. It is selected by the signed application, never
/// by a remote feed, preferences or a saved private GitHub connection.
struct PublicUpdateChannel: Equatable {
    static let bundleIdentifier = "io.github.esatakpunar.heybe"
    static let repository = "esatakpunar/heybe"
    /// Served by the website: GitHub's "latest release" address skips pre-releases.
    static let feed = "https://esatakpunar.github.io/heybe/appcast.xml"
    static let publicKey = "fJiAquWxu74tiGuKsp3U04JZWTzD2KXHtvtAWOILFzU="

    let feedURL: URL

    init?(info: [String: Any]) {
        let feed = info["SUFeedURL"] as? String
        guard info["CFBundleIdentifier"] as? String == Self.bundleIdentifier,
              info["ClipboardLinePublicUpdateRepository"] as? String == Self.repository,
              feed == Self.feed,
              info["SUPublicEDKey"] as? String == Self.publicKey,
              info["SURequireSignedFeed"] as? Bool == true,
              info["SUVerifyUpdateBeforeExtraction"] as? Bool == true,
              (info["SUSignedFeedFailureExpirationInterval"] as? NSNumber)?.doubleValue == 0,
              info["SUAllowsAutomaticUpdates"] as? Bool == false,
              info["SUAutomaticallyUpdate"] as? Bool == false,
              info["SUEnableSystemProfiling"] as? Bool == false,
              let feed, let url = URL(string: feed) else { return nil }
        feedURL = url
    }

    /// Preserve the existing update opt-out when moving from the private client.
    /// No credential is read, authorized, migrated or deleted by this operation.
    static func automaticChecksEnabled(in defaults: UserDefaults) -> Bool {
        if let previous = defaults.object(forKey: AutomaticUpdateSchedule.preferenceKey) as? Bool { return previous }
        return defaults.object(forKey: "SUEnableAutomaticChecks") as? Bool ?? true
    }
}
