// Adapted from mebokihq/meboki (Packages/Core/Sources/MebokiCore/Entitlement.swift): Meboki Voice has no free mode,
// so after the trial (or with a revoked or expired key) the app is `locked`: dictation stops, the rest keeps working.
import Foundation

/// Why dictation is locked.
public enum LockReason: Sendable, Equatable {
    case trialEnded, revoked, expired

    public var message: String {
        switch self {
        case .trialEnded: LicenceText.trialEnded
        case .revoked: LicenceText.revoked
        case .expired: LicenceText.expired
        }
    }
}

extension LicenceInfo {
    /// A corporate key past its end date plus the grace period. Personal keys never expire.
    public func isExpired(now: Date) -> Bool {
        guard let exp = expires else { return false }
        return now > exp.addingTimeInterval(Double(Entitlement.expiryGraceDays) * 86_400)
    }
}

/// What the user gets right now. Pure: the app feeds it the stored licence, the revoked list and the trial.
public enum Entitlement: Sendable, Equatable {
    case licensed(LicenceInfo)
    case trial(daysLeft: Int)
    case locked(LockReason)

    /// Licensed or in the trial: dictation works.
    public var canDictate: Bool {
        if case .locked = self { return false }
        return true
    }

    public var isLicensed: Bool {
        if case .licensed = self { return true }
        return false
    }

    /// Corporate keys get 14 days after `exp` before they stop.
    public static let expiryGraceDays = 14

    /// - `licence`: result of `LicenceKey.verify` on the stored key, nil when none is stored.
    /// - A valid licence that isn't revoked or expired is `licensed`. A revoked or expired one, or none, is the
    ///   trial while it is on, otherwise locked (reason: revoked, expired, or trialEnded).
    public static func resolve(licence: Result<LicenceInfo, LicenceError>?, revoked: RevokedList?, trial: TrialClock,
                               now: Date, calendar: Calendar) -> Entitlement {
        var reason = LockReason.trialEnded
        if case .success(let info)? = licence {
            if revoked?.contains(info.kid) == true {
                reason = .revoked
            } else if info.isExpired(now: now) {
                reason = .expired
            } else {
                return .licensed(info)
            }
        }
        if trial.isActive(now: now, calendar: calendar) {
            return .trial(daysLeft: trial.daysLeft(now: now, calendar: calendar))
        }
        return .locked(reason)
    }
}
