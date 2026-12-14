// Adapted from mebokihq/meboki (Packages/Core/Tests/MebokiCoreTests/LicenceNoticeTests.swift).
import Foundation
import Testing
@testable import MebokiVoiceCore

@Suite struct LicenceNoticeTests {
    let none = LicenceNoticeFlags()

    private func info(_ kid: String) -> LicenceInfo {
        LicenceInfo(kid: kid, email: "a@b.c", type: .personal, seats: 1, issued: Date(), expires: nil, key: "MEBOKI-VOICE-x.y")
    }

    @Test func trialEndedOnce() {
        let n = LicenceNotices.windowNotice(entitlement: .locked(.trialEnded), kid: nil, flags: none, onboardingBusy: false)
        #expect(n == .trialEnded)
        let shown = none.marking(.trialEnded)
        #expect(LicenceNotices.windowNotice(entitlement: .locked(.trialEnded), kid: nil, flags: shown, onboardingBusy: false) == nil)
    }

    @Test func waitsForOnboarding() {
        #expect(LicenceNotices.windowNotice(entitlement: .locked(.trialEnded), kid: nil, flags: none, onboardingBusy: true) == nil)
    }

    @Test func noWindowInTrialOrLicensed() {
        #expect(LicenceNotices.windowNotice(entitlement: .trial(daysLeft: 3), kid: nil, flags: none, onboardingBusy: false) == nil)
        #expect(LicenceNotices.windowNotice(entitlement: .licensed(info("K1")), kid: "K1", flags: none, onboardingBusy: false) == nil)
    }

    @Test func revokedOncePerKey() {
        let n = LicenceNotices.windowNotice(entitlement: .locked(.revoked), kid: "K1", flags: none, onboardingBusy: false)
        #expect(n == .revoked(kid: "K1"))
        let f = none.marking(n!)
        #expect(f.trialEndNoticeShown)
        #expect(LicenceNotices.windowNotice(entitlement: .locked(.revoked), kid: "K1", flags: f, onboardingBusy: false) == nil)
        // Another key revoked later gets its own notice.
        #expect(LicenceNotices.windowNotice(entitlement: .locked(.revoked), kid: "K2", flags: f, onboardingBusy: false) == .revoked(kid: "K2"))
    }

    @Test func expiredNotice() {
        #expect(LicenceNotices.windowNotice(entitlement: .locked(.expired), kid: "K3", flags: none, onboardingBusy: false) == .expired(kid: "K3"))
    }

    @Test func trialEndedNeverAfterKeyNotice() {
        // The key notice settled the end of the trial; removing the key later shows nothing more.
        let f = none.marking(.revoked(kid: "K1"))
        #expect(LicenceNotices.windowNotice(entitlement: .locked(.trialEnded), kid: nil, flags: f, onboardingBusy: false) == nil)
    }

    // MARK: Trial toasts

    private func trialMessage(_ left: Int, counted: Bool = true, flags: LicenceNoticeFlags = LicenceNoticeFlags(),
                            busy: Bool = false, entitlement: Entitlement? = nil) -> TrialMessage? {
        LicenceNotices.trialMessageDue(entitlement: entitlement ?? .trial(daysLeft: left), daysLeft: left,
                                     todayCounted: counted, flags: flags, onboardingBusy: busy)
    }

    @Test func lastDayMessage() {
        #expect(trialMessage(1) == .lastDay)
        #expect(trialMessage(1, flags: LicenceNoticeFlags(lastDayNoticeShown: true)) == nil)
        #expect(trialMessage(4) == nil)
        #expect(trialMessage(1, busy: true) == nil)
        #expect(trialMessage(1, entitlement: .licensed(info("K1"))) == nil)
        #expect(trialMessage(0, entitlement: .locked(.trialEnded)) == nil)
    }

    @Test func twoDaysMessageOnTheSixthDay() {
        #expect(trialMessage(2) == .twoDaysLeft)
        // Not before the day's first check (today not counted yet: daysLeft 2 is then the 5th day done).
        #expect(trialMessage(2, counted: false) == nil)
        #expect(trialMessage(1, counted: false) == nil)
        #expect(trialMessage(3) == nil)
        // Once.
        let shown = none.marking(.twoDaysLeft)
        #expect(trialMessage(2, flags: shown) == nil)
        // The 7th day after it: the last-day toast still comes.
        #expect(trialMessage(1, flags: shown) == .lastDay)
        #expect(trialMessage(2, entitlement: .licensed(info("K1"))) == nil)
        #expect(trialMessage(2, busy: true) == nil)
    }

    @Test func updateOnTheSeventhDayGetsOnlyTheLastDayMessage() {
        #expect(trialMessage(1) == .lastDay)
        let f = none.marking(TrialMessage.lastDay)
        #expect(f.twoDaysNoticeShown && f.lastDayNoticeShown)
        #expect(trialMessage(2, flags: f) == nil)
    }

    @Test func buySourceURL() {
        let u = BuySource.lockedKey.url(checkout: URL(string: "https://meboki.com/api/voice-checkout?source=old&x=1")!)
        #expect(u.absoluteString == "https://meboki.com/api/voice-checkout?x=1&source=locked-key")
    }
}
