// Adapted from mebokihq/meboki (Packages/Core/Sources/MebokiCore/LicenceNotice.swift): the trial-ended window and
// the two trial messages; no free-mode reminders (Meboki Voice has no free mode).
import Foundation

/// Which one-time licence window is due.
public enum LicenceNotice: Sendable, Equatable {
    /// The trial ended: the "Your trial has ended" window.
    case trialEnded
    /// The stored key was refunded or cancelled (`kid`): the "no longer valid" window.
    case revoked(kid: String)
    /// The stored key expired (`kid`): the same window, other wording.
    case expired(kid: String)
}

/// The notice flags the app keeps in its settings.
public struct LicenceNoticeFlags: Sendable, Equatable {
    public var trialEndNoticeShown: Bool
    public var lastDayNoticeShown: Bool
    public var twoDaysNoticeShown: Bool
    public var revokedNoticeShownKid: String?

    public init(trialEndNoticeShown: Bool = false, lastDayNoticeShown: Bool = false, twoDaysNoticeShown: Bool = false,
                revokedNoticeShownKid: String? = nil) {
        self.trialEndNoticeShown = trialEndNoticeShown
        self.lastDayNoticeShown = lastDayNoticeShown
        self.twoDaysNoticeShown = twoDaysNoticeShown
        self.revokedNoticeShownKid = revokedNoticeShownKid
    }

    /// The flags after `notice` was shown. A key notice also settles the trial-end notice: one window at the end
    /// of the trial, never a second one after the key is removed.
    public func marking(_ notice: LicenceNotice) -> LicenceNoticeFlags {
        var f = self
        f.trialEndNoticeShown = true
        switch notice {
        case .trialEnded: break
        case .revoked(let kid), .expired(let kid): f.revokedNoticeShownKid = kid
        }
        return f
    }

    /// The flags after a trial message was shown. The last-day one also settles the 2-days one.
    public func marking(_ message: TrialMessage) -> LicenceNoticeFlags {
        var f = self
        f.twoDaysNoticeShown = true
        if message == .lastDay { f.lastDayNoticeShown = true }
        return f
    }
}

/// An island message during the trial.
public enum TrialMessage: Sendable, Equatable {
    /// The 6th active day: "2 days of the trial left".
    case twoDaysLeft
    /// The 7th active day: "Last day of the trial".
    case lastDay

    public var buySource: BuySource { self == .twoDaysLeft ? .trialTwoDays : .trialLastDay }
}

/// Where a Buy click came from: one word added to the checkout link (`?source=`), nothing else. It names the
/// button or notice that was clicked and identifies no one.
public enum BuySource: String, Sendable, CaseIterable {
    case trialTwoDays = "trial-2days"
    case trialLastDay = "trial-lastday"
    case trialEnded = "trial-ended"
    case lockedKey = "locked-key"
    case popover
    case menu
    case settings

    /// `checkout` with `?source=<value>` (a query it already has is kept, an older `source` replaced).
    public func url(checkout: URL) -> URL {
        guard var c = URLComponents(url: checkout, resolvingAgainstBaseURL: false) else { return checkout }
        c.queryItems = (c.queryItems ?? []).filter { $0.name != "source" } + [URLQueryItem(name: "source", value: rawValue)]
        return c.url ?? checkout
    }
}

public enum LicenceNotices {
    /// The window due now, if any. Called at launch, at a day change, at key-down and when onboarding closes; the
    /// answer depends only on the current state, so each call is safe to repeat.
    /// - `kid`: the stored key's ID (nil without a key), for the per-key notice.
    /// - `onboardingBusy`: onboarding isn't done or its window is open; nothing shows over it.
    public static func windowNotice(entitlement: Entitlement, kid: String?, flags: LicenceNoticeFlags,
                                    onboardingBusy: Bool) -> LicenceNotice? {
        guard !onboardingBusy, case .locked(let reason) = entitlement else { return nil }
        switch reason {
        case .trialEnded:
            return flags.trialEndNoticeShown ? nil : .trialEnded
        case .revoked, .expired:
            guard let kid, flags.revokedNoticeShownKid != kid else { return nil }
            return reason == .revoked ? .revoked(kid: kid) : .expired(kid: kid)
        }
    }

    /// The trial message due now, if any: on the 6th active day "2 days left", on the 7th "Last day", each once,
    /// after the day's first dictation (`todayCounted`), and not while onboarding is open. A user who reaches the
    /// 7th day without the 6th gets only the last-day one. Never for a licensed or locked user.
    /// - `daysLeft`: `TrialClock.daysLeft` (today counts as left once it is stored, so 1 is the last day).
    public static func trialMessageDue(entitlement: Entitlement, daysLeft: Int, todayCounted: Bool,
                                       flags: LicenceNoticeFlags, onboardingBusy: Bool) -> TrialMessage? {
        guard !onboardingBusy, todayCounted, case .trial = entitlement else { return nil }
        switch daysLeft {
        case 1: return flags.lastDayNoticeShown ? nil : .lastDay
        case 2: return flags.twoDaysNoticeShown || flags.lastDayNoticeShown ? nil : .twoDaysLeft
        default: return nil
        }
    }
}
