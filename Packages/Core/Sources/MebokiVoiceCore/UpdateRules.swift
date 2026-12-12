// Adapted from mebokihq/meboki (Packages/Core/Sources/MebokiCore/UpdateRules.swift): UpdateFeed and UpdateTiming
// as there; the popup badge is left out (Meboki Voice has no correction popups); version order is AppVersion.
import Foundation

/// Where an official build looks for updates: the feed address and the public key its updates are signed with.
/// Both come from the app's Info.plist (`SUFeedURL`, `SUPublicEDKey`), which only a release build carries; a
/// build without them (from source, a fork) has no updater at all.
public struct UpdateFeed: Equatable, Sendable {
    public let url: URL
    public let publicKey: String

    /// Nil unless the feed is HTTPS (or plain HTTP on this Mac itself, for a local test feed) and the key is
    /// a base64 Ed25519 public key (32 bytes).
    public init?(feed: String?, publicKey: String?) {
        guard let feed = feed?.trimmingCharacters(in: .whitespacesAndNewlines), !feed.isEmpty,
              let key = publicKey?.trimmingCharacters(in: .whitespacesAndNewlines),
              Data(base64Encoded: key)?.count == 32,
              let url = URL(string: feed), let host = url.host, !host.isEmpty else { return nil }
        switch url.scheme?.lowercased() {
        case "https": break
        case "http": guard Self.isLoopback(host) else { return nil }
        default: return nil
        }
        self.url = url
        self.publicKey = key
    }

    /// A feed served from this Mac (the local update test).
    public var isLocal: Bool { Self.isLoopback(url.host ?? "") }

    static func isLoopback(_ host: String) -> Bool {
        host == "127.0.0.1" || host == "localhost" || host == "::1" || host == "[::1]"
    }
}

/// When a downloaded update may be installed without asking ("Install updates automatically"): the install
/// quits and reopens the app, so it waits until no dictation runs, no window of the app is open, and the user
/// has been away from the keyboard and mouse for a while.
public enum UpdateTiming {
    /// How long the keyboard and mouse must have been still.
    public static let quietSeconds: TimeInterval = 120

    public static func canInstallNow(busy: Bool, secondsSinceInput: TimeInterval) -> Bool {
        !busy && secondsSinceInput >= quietSeconds
    }
}

/// Dotted version numbers ("0.1.0").
public enum AppVersion {
    /// "1.0.10" is newer than "1.0.9"; missing parts count as 0 ("1.1" == "1.1.0"). A version that isn't
    /// dotted numbers ("dev") is never newer and nothing is newer than it.
    public static func isNewer(_ a: String, than b: String) -> Bool {
        guard let x = parts(a), let y = parts(b) else { return false }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    private static func parts(_ v: String) -> [Int]? {
        let p = v.trimmingCharacters(in: .whitespaces).split(separator: ".", omittingEmptySubsequences: false)
        let n = p.compactMap { Int($0) }
        return !p.isEmpty && n.count == p.count ? n : nil
    }
}

/// The words the app uses for updates (Settings, the popover, the menu).
public enum UpdateText {
    public static let checkNow = "Check for Updates…"
    public static let automaticChecks = "Check for updates automatically"
    public static let automaticChecksDetail = "Once a day, Meboki Voice asks whether a new version is out. Nothing about you is sent."
    public static let automaticInstall = "Install updates automatically"
    public static let automaticInstallDetail = "Installs a new version while you're away from the Mac. Off: Meboki Voice shows the update and waits for you."

    /// Settings › Privacy › Updates.
    public static func privacyDetail(automaticChecks: Bool) -> String {
        automaticChecks
            ? "Once a day: the public list of versions from meboki.com. No audio, text or anything about you."
            : "Off. Meboki Voice looks for a new version only when you ask."
    }

    public static func available(_ version: String) -> String { "Update available · \(version)" }

    /// "Checked today at 14:05", "Checked 12 Nov"; nil before the first check.
    public static func lastChecked(_ date: Date?, now: Date = Date(), calendar: Calendar = .current,
                                   locale: Locale = .current) -> String? {
        guard let date else { return nil }
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = locale
        if calendar.isDate(date, inSameDayAs: now) {
            f.dateStyle = .none
            f.timeStyle = .short
            return "Checked today at \(f.string(from: date))"
        }
        f.dateStyle = .medium
        f.timeStyle = .none
        return "Checked \(f.string(from: date))"
    }
}
