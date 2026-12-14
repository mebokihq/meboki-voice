// Adapted from mebokihq/meboki (Packages/Core/Tests/MebokiCoreTests/LicenceTests.swift).
import Foundation
import CryptoKit
import Testing
@testable import MebokiVoiceCore

/// Test signer: a throwaway key pair made at run time. The production key never appears here.
struct TestSigner {
    let priv = Curve25519.Signing.PrivateKey()
    var pub: Data { priv.publicKey.rawRepresentation }

    func key(kid: String = "ABCDEFGHIJKLMNOP", email: String = "a@example.com", type: String = "personal", seats: Int = 1,
             iat: String = "2026-11-18T21:08:01.000Z", exp: String? = nil, v: Int = 1,
             prod: String = "voice") -> String {
        var json = "{\"v\":\(v),\"prod\":\"\(prod)\",\"kid\":\"\(kid)\",\"email\":\"\(email)\",\"type\":\"\(type)\",\"seats\":\(seats),\"iat\":\"\(iat)\""
        if let exp { json += ",\"exp\":\"\(exp)\"" }
        json += "}"
        return signed(Data(json.utf8))
    }

    func signed(_ payload: Data) -> String {
        let sig = try! priv.signature(for: payload)
        return "MEBOKI-VOICE-\(b64u(payload)).\(b64u(sig))"
    }

    func revoked(issued: String, kids: [String], v: Int = 1) -> Data {
        let list = "{\"v\":\(v),\"issued\":\"\(issued)\",\"kids\":[" + kids.map { "\"\($0)\"" }.joined(separator: ",") + "]}"
        let payload = Data(list.utf8)
        let sig = try! priv.signature(for: payload)
        return Data("{\"payload\":\"\(b64u(payload))\",\"sig\":\"\(b64u(sig))\"}".utf8)
    }
}

func b64u(_ d: Data) -> String {
    d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

@Suite struct LicenceKeyTests {
    let signer = TestSigner()

    @Test func verifiesAndReadsPayload() throws {
        let key = signer.key(email: "buyer@example.com", seats: 2)
        let info = try LicenceKey.verify(key, publicKey: signer.pub).get()
        #expect(info.kid == "ABCDEFGHIJKLMNOP")
        #expect(info.email == "buyer@example.com")
        #expect(info.type == .personal)
        #expect(info.seats == 2)
        #expect(info.expires == nil)
        #expect(info.key == key)
        #expect(info.issued == Date(timeIntervalSince1970: 1_795_036_081))
    }

    @Test func corporateExpiry() throws {
        let info = try LicenceKey.verify(signer.key(type: "corporate", exp: "2027-11-18T21:08:01.000Z"), publicKey: signer.pub).get()
        #expect(info.type == .corporate)
        #expect(info.expires == Date(timeIntervalSince1970: 1_795_036_081 + 365 * 86_400))
    }

    @Test func cleansPastedText() throws {
        let key = signer.key()
        let wrapped = stride(from: 0, to: key.count, by: 60).map { i -> String in
            let s = key.index(key.startIndex, offsetBy: i)
            return String(key[s..<key.index(s, offsetBy: min(60, key.count - i))])
        }.joined(separator: "\n  ")
        let variants = [key, wrapped, "\"\(key)\"", "<\(key)>", "'\(key)'", "Licence key: \(key)", "Licence key:\n\(key)\n",
                        "Your key is \(wrapped)\n\nThanks for buying!", "  \(key)  \r\n", "“\(key)”"]
        for v in variants {
            #expect(LicenceKey.clean(v) == key, "variant: \(v.prefix(40))")
            #expect((try? LicenceKey.verify(v, publicKey: signer.pub).get())?.kid == "ABCDEFGHIJKLMNOP")
        }
    }

    @Test func notAKey() {
        for text in ["", "hello", "MEBOKI-VOICE-", "MEBOKI-VOICE-abc", "licence 1234", "MEBOKI-abc"] {
            #expect(LicenceKey.verify(text, publicKey: signer.pub) == .failure(.notAKey), "\(text)")
        }
    }

    @Test func damaged() {
        let key = signer.key()
        let parts = key.dropFirst(13).split(separator: ".").map(String.init)
        // Tampered payload (signature no longer matches).
        let other = signer.key(email: "evil@example.com")
        let otherPayload = other.dropFirst(13).split(separator: ".").map(String.init)[0]
        #expect(LicenceKey.verify("MEBOKI-VOICE-\(otherPayload).\(parts[1])", publicKey: signer.pub) == .failure(.damaged))
        // Truncated signature, garbage characters, signature from another key.
        #expect(LicenceKey.verify(String(key.dropLast(10)), publicKey: signer.pub) == .failure(.damaged))
        #expect(LicenceKey.verify(key, publicKey: TestSigner().pub) == .failure(.damaged))
        // Signed, but not JSON.
        #expect(LicenceKey.verify(signer.signed(Data("nope".utf8)), publicKey: signer.pub) == .failure(.damaged))
        // Signed JSON with an unknown type or a bad date.
        #expect(LicenceKey.verify(signer.key(type: "gold"), publicKey: signer.pub) == .failure(.damaged))
        #expect(LicenceKey.verify(signer.key(iat: "yesterday"), publicKey: signer.pub) == .failure(.damaged))
        // A bad public key never verifies.
        #expect(LicenceKey.verify(key, publicKey: Data([1, 2, 3])) == .failure(.damaged))
    }

    @Test func newerFormat() {
        #expect(LicenceKey.verify(signer.key(v: 2), publicKey: signer.pub) == .failure(.newerFormat))
        #expect(LicenceKey.verify(signer.key(v: 0), publicKey: signer.pub) == .failure(.damaged))
    }

    @Test func messages() {
        #expect(LicenceError.notAKey.message.hasPrefix("That doesn't look like a Meboki Voice licence key."))
        #expect(LicenceError.otherProduct.message.hasPrefix("That's a licence key for Meboki, the grammar app."))
        #expect(LicenceError.damaged.message.hasPrefix("This key is incomplete or was changed."))
        #expect(LicenceError.newerFormat.message == "This key needs a newer version of Meboki Voice.")
        #expect(LicenceText.revoked == "This licence was refunded or cancelled. Questions: support@meboki.com")
    }

    @Test func productionKeyIs32Bytes() {
        #expect(LicenceKey.productionPublicKey.count == 32)
        #expect(LicenceKey.sandboxPublicKey.count == 32)
        #expect(LicenceKey.sandboxPublicKey != LicenceKey.productionPublicKey)
    }

    /// A Meboki (grammar app) key, signed with Meboki's real test-payment key: recognised only to say so.
    static let mebokiKey = "MEBOKI-eyJ2IjoxLCJraWQiOiJTQU5EQk9YRklYVFVSRTAxIiwiZW1haWwiOiJ0ZXN0QGV4YW1wbGUuY29tIiwidHlwZSI6InBlcnNvbmFsIiwic2VhdHMiOjEsImlhdCI6IjIwMjYtMTEtMTlUMTA6MDA6MDAuMDAwWiJ9.1Jz9zVB8S7EmAycFd0gA9V9D-HSV0UJaho_uKqOay5i3uIb_LtyqxRGpePLpYHWPqD0tKd0BGCJ0wNzRLoqEDw"

    @Test func mebokiKeyIsOtherProduct() {
        #expect(LicenceKey.verify(Self.mebokiKey, sandboxAllowed: false) == .failure(.otherProduct))
        #expect(LicenceKey.verify("Licence key:\n" + Self.mebokiKey, sandboxAllowed: true) == .failure(.otherProduct))
        // A broken Meboki key is just not a key.
        #expect(LicenceKey.verify(String(Self.mebokiKey.dropLast(5)), sandboxAllowed: false) == .failure(.notAKey))
        // A Meboki-shaped key signed by someone else is not a key either.
        #expect(LicenceKey.verify(signer.key().replacingOccurrences(of: "MEBOKI-VOICE-", with: "MEBOKI-"), publicKey: signer.pub) == .failure(.notAKey))
    }

    @Test func otherProductPayloadIsDamaged() {
        #expect(LicenceKey.verify(signer.key(prod: "grammar"), publicKey: signer.pub) == .failure(.damaged))
        // A Meboki-format payload (no prod) under the Voice prefix.
        let noProd = Data("{\"v\":1,\"kid\":\"K\",\"email\":\"a@b.c\",\"type\":\"personal\",\"seats\":1,\"iat\":\"2026-11-18T21:08:01.000Z\"}".utf8)
        #expect(LicenceKey.verify(signer.signed(noProd), publicKey: signer.pub) == .failure(.damaged))
    }

    @Test func sandboxFallbackKeepsErrors() {
        #expect(LicenceKey.verify(String(signer.key().dropLast(4)), sandboxAllowed: true) == .failure(.damaged))
        #expect(LicenceKey.verify("hello", sandboxAllowed: true) == .failure(.notAKey))
        #expect(LicenceKey.verify(signer.key(), sandboxAllowed: true) == .failure(.damaged))
    }

    /// Signed by the licence server's own signing code (product `voice`) with a throwaway key pair, not
    /// the production pair; the second key is the same payload as a Meboki key from the same code.
    @Test func workerFixture() throws {
        let pub = Data(base64Encoded: "D9V4u6twVK1y8zy+tulgp9/vo93PP6JPsZi8HoCE8EU=")!
        let voice = "MEBOKI-VOICE-eyJ2IjoxLCJwcm9kIjoidm9pY2UiLCJraWQiOiJBQkNERUZHSElKS0xNTk9QIiwiZW1haWwiOiJidXllckBleGFtcGxlLmNvbSIsInR5cGUiOiJwZXJzb25hbCIsInNlYXRzIjoxLCJpYXQiOiIyMDI2LTEyLTEyVDEwOjAwOjAwLjAwMFoifQ.rNNzzrYOS3C21kzRaYtN-0fnjBccakitSCB1_NmscwRTf25u-t3V_8dETxKoiV7I7wx45siBkEzDIUXPR6QzBg"
        let meboki = "MEBOKI-eyJ2IjoxLCJraWQiOiJBQkNERUZHSElKS0xNTk9QIiwiZW1haWwiOiJidXllckBleGFtcGxlLmNvbSIsInR5cGUiOiJwZXJzb25hbCIsInNlYXRzIjoxLCJpYXQiOiIyMDI2LTEyLTEyVDEwOjAwOjAwLjAwMFoifQ.q6XQkLsRvdrogJLJYoi5TIrY_WMbJiMi8Y02Dx8sdJXQiYswhHkkm-62IAch-mPLHRGwu4dKHjyx7m1kkbLRCw"
        let info = try LicenceKey.verify(voice, publicKey: pub).get()
        #expect(info.kid == "ABCDEFGHIJKLMNOP" && info.email == "buyer@example.com" && info.seats == 1 && info.type == .personal)
        #expect(LicenceKey.verify(voice) == .failure(.damaged))
        // A Meboki-format key from the same signer is not a Voice key.
        #expect(LicenceKey.verify(meboki, publicKey: pub) == .failure(.notAKey))
    }

    @Test func sandboxOnlyInDebug() {
        #if DEBUG
        #expect(LicenceKey.acceptsSandboxKeys)
        #else
        #expect(!LicenceKey.acceptsSandboxKeys)
        #endif
    }
}

@Suite struct RevokedListTests {
    let signer = TestSigner()

    @Test func parses() throws {
        let body = signer.revoked(issued: "2026-11-18T10:00:00.000Z", kids: ["B", "A"])
        let list = try #require(RevokedList.parse(body, publicKey: signer.pub))
        #expect(list.kids == ["A", "B"])
        #expect(list.contains("A") && !list.contains("C"))
        #expect(list.raw == body)
    }

    @Test func rejectsBadInput() {
        let body = signer.revoked(issued: "2026-11-18T10:00:00.000Z", kids: ["A"])
        #expect(RevokedList.parse(body, publicKey: TestSigner().pub) == nil)
        #expect(RevokedList.parse(Data("garbage".utf8), publicKey: signer.pub) == nil)
        #expect(RevokedList.parse(signer.revoked(issued: "2026-11-18T10:00:00.000Z", kids: [], v: 2), publicKey: signer.pub) == nil)
        // Tampered: payload swapped for another list's, same signature.
        let a = try! JSONSerialization.jsonObject(with: body) as! [String: String]
        let b = try! JSONSerialization.jsonObject(with: signer.revoked(issued: "2026-11-18T10:00:00.000Z", kids: [])) as! [String: String]
        let tampered = try! JSONSerialization.data(withJSONObject: ["payload": b["payload"]!, "sig": a["sig"]!])
        #expect(RevokedList.parse(tampered, publicKey: signer.pub) == nil)
    }

    @Test func newerWins() throws {
        let old = try #require(RevokedList.parse(signer.revoked(issued: "2026-11-18T10:00:00.000Z", kids: ["A"]), publicKey: signer.pub))
        let new = try #require(RevokedList.parse(signer.revoked(issued: "2026-11-19T10:00:00.000Z", kids: []), publicKey: signer.pub))
        #expect(RevokedList.newer(current: old, candidate: new) == new)
        #expect(RevokedList.newer(current: new, candidate: old) == new)
        #expect(RevokedList.newer(current: old, candidate: nil) == old)
        #expect(RevokedList.newer(current: nil, candidate: old) == old)
        #expect(RevokedList.newer(current: nil, candidate: nil) == nil)
    }
}

@Suite struct TrialClockTests {
    var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }
    func date(_ day: Int, _ hour: Int = 12) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    @Test func freshInstall() {
        let t = TrialClock()
        #expect(t.isActive(now: date(1), calendar: cal))
        #expect(t.daysLeft(now: date(1), calendar: cal) == 7)
        #expect(!t.isLastDay(now: date(1), calendar: cal))
    }

    @Test func dayStrings() {
        #expect(TrialClock.dayString(date(5), calendar: cal) == "2026-12-05")
        // 23:30 UTC on Dec 5 is already Dec 6 in Berlin.
        let late = Date(timeIntervalSince1970: date(5, 0).timeIntervalSince1970 + 23.5 * 3600)
        #expect(TrialClock.dayString(late, calendar: cal) == "2026-12-05")
        #expect(TrialClock.dayString(late.addingTimeInterval(3600), calendar: cal) == "2026-12-06")
    }

    @Test func onlyCheckedDaysCount() {
        var t = TrialClock()
        t.recordDictation(now: date(1), calendar: cal)
        t.recordDictation(now: date(1, 18), calendar: cal)
        #expect(t.days.count == 1)
        #expect(t.daysLeft(now: date(1), calendar: cal) == 7)
        #expect(t.daysLeft(now: date(2), calendar: cal) == 6)
        // Ten idle days pass; nothing is lost.
        #expect(t.isActive(now: date(12), calendar: cal))
        #expect(t.daysLeft(now: date(12), calendar: cal) == 6)
    }

    @Test func seventhDayLastsUntilMidnight() {
        var t = TrialClock()
        for d in 1...7 { t.recordDictation(now: date(d), calendar: cal) }
        #expect(t.days.count == 7)
        #expect(t.isActive(now: date(7, 23), calendar: cal))
        #expect(t.isLastDay(now: date(7, 23), calendar: cal))
        #expect(t.daysLeft(now: date(7), calendar: cal) == 1)
        #expect(!t.isActive(now: date(8, 0), calendar: cal))
        #expect(t.daysLeft(now: date(8), calendar: cal) == 0)
        t.recordDictation(now: date(8), calendar: cal)
        #expect(t.days.count == 7)
        #expect(!t.isActive(now: date(8), calendar: cal))
    }

    @Test func lastDayBeforeFirstCheck() {
        var t = TrialClock()
        for d in 1...6 { t.recordDictation(now: date(d), calendar: cal) }
        #expect(t.isLastDay(now: date(7), calendar: cal))
        #expect(t.daysLeft(now: date(7), calendar: cal) == 1)
        #expect(t.daysLeft(now: date(6), calendar: cal) == 2)
    }

    @Test func rollbackDoesNotRevive() {
        var t = TrialClock()
        for d in 1...7 { t.recordDictation(now: date(d), calendar: cal) }
        t.observe(now: date(10), calendar: cal)
        // The clock goes back to day 7: still the later day.
        #expect(!t.isActive(now: date(7), calendar: cal))
        t.recordDictation(now: date(3), calendar: cal)
        #expect(t.days.count == 7)
        #expect(t.today(now: date(3), calendar: cal) == "2026-12-10")
    }

    // Replaces `rollbackDoesNotAddDays`, which encoded the old behaviour (an earlier real day was dropped).
    @Test func earlierRealDayStillCounts() {
        var t = TrialClock()
        t.recordDictation(now: date(5), calendar: cal)
        t.recordDictation(now: date(2), calendar: cal)
        #expect(t.days == ["2026-12-02", "2026-12-05"])
        #expect(t.lastSeen == "2026-12-05")
    }

    @Test func forwardJumpThenBackKeepsCounting() {
        var t = TrialClock()
        t.recordDictation(now: date(1), calendar: cal)
        // The date is wrong for one launch (30 days ahead), then right again.
        t.observe(now: date(1).addingTimeInterval(30 * 86_400), calendar: cal)
        for d in 2...6 {
            t.recordDictation(now: date(d), calendar: cal)
            #expect(t.days.count == d)
            #expect(t.days.last == "2026-12-0\(d)")
        }
        #expect(t.isActive(now: date(6), calendar: cal))
        t.recordDictation(now: date(7), calendar: cal)
        #expect(t.days.count == 7)
        // Seven real active days: over (the later day seen keeps it over).
        #expect(!t.isActive(now: date(7), calendar: cal))
        #expect(t.daysLeft(now: date(8), calendar: cal) == 0)
    }

    @Test func forwardJumpCheckDoesNotFreeze() {
        var t = TrialClock()
        // A check while the clock is 30 days ahead stores that real (wrong) day once, then the real days follow.
        let ahead = date(1).addingTimeInterval(30 * 86_400)
        t.recordDictation(now: ahead, calendar: cal)
        t.recordDictation(now: date(2), calendar: cal)
        t.recordDictation(now: date(3), calendar: cal)
        #expect(t.days.count == 3)
    }

    @Test func rollbackToCountedSeventhDayStaysOver() {
        var t = TrialClock()
        for d in 1...7 { t.recordDictation(now: date(d), calendar: cal) }
        #expect(t.isActive(now: date(7), calendar: cal))
        t.observe(now: date(8), calendar: cal)
        #expect(!t.isActive(now: date(8), calendar: cal))
        #expect(!t.isActive(now: date(7), calendar: cal))
        t.recordDictation(now: date(7), calendar: cal)
        #expect(!t.isActive(now: date(7), calendar: cal))
    }

    @Test func dayStringIsGregorianWhateverTheCalendar() {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = cal.timeZone
        #expect(TrialClock.dayString(date(5), calendar: buddhist) == "2026-12-05")
        var japanese = Calendar(identifier: .japanese)
        japanese.timeZone = cal.timeZone
        #expect(TrialClock.dayString(date(5), calendar: japanese) == "2026-12-05")
    }

    @Test func mergeAndCodable() throws {
        let a = TrialClock(days: ["2026-12-01", "2026-12-02"], lastSeen: "2026-12-02")
        let b = TrialClock(days: ["2026-12-02", "2026-12-04"], lastSeen: "2026-12-04")
        let m = a.merged(with: b)
        #expect(m.days == ["2026-12-01", "2026-12-02", "2026-12-04"])
        #expect(m.lastSeen == "2026-12-04")
        #expect(a.merged(with: TrialClock()) == a)
        let many = TrialClock(days: (1...9).map { "2026-12-0\($0)" })
        #expect(many.days.count == 7)
        let back = try JSONDecoder().decode(TrialClock.self, from: JSONEncoder().encode(m))
        #expect(back == m)
    }
}

@Suite struct EntitlementTests {
    let signer = TestSigner()
    var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func info(type: String = "personal", exp: Date? = nil) throws -> LicenceInfo {
        var expStr: String?
        if let exp {
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            expStr = f.string(from: exp)
        }
        return try LicenceKey.verify(signer.key(type: type, exp: expStr), publicKey: signer.pub).get()
    }

    var usedUp: TrialClock { TrialClock(days: (1...7).map { "2026-01-0\($0)" }, lastSeen: "2026-01-07") }

    func list(_ kids: [String]) -> RevokedList {
        RevokedList.parse(signer.revoked(issued: "2026-11-18T10:00:00.000Z", kids: kids), publicKey: signer.pub)!
    }

    @Test func licensed() throws {
        let i = try info()
        let e = Entitlement.resolve(licence: .success(i), revoked: nil, trial: usedUp, now: now, calendar: cal)
        #expect(e == .licensed(i))
        #expect(e.canDictate)
        #expect(Entitlement.resolve(licence: .success(i), revoked: list(["OTHER"]), trial: usedUp, now: now, calendar: cal) == .licensed(i))
    }

    @Test func trial() {
        let e = Entitlement.resolve(licence: nil, revoked: nil, trial: TrialClock(), now: now, calendar: cal)
        #expect(e == .trial(daysLeft: 7))
        #expect(e.canDictate)
        // A bad stored key doesn't block the trial.
        let bad = Entitlement.resolve(licence: .failure(.damaged), revoked: nil, trial: TrialClock(), now: now, calendar: cal)
        #expect(bad == .trial(daysLeft: 7))
    }

    @Test func lockedTrialEnded() {
        #expect(Entitlement.resolve(licence: nil, revoked: nil, trial: usedUp, now: now, calendar: cal) == .locked(.trialEnded))
        #expect(Entitlement.resolve(licence: .failure(.notAKey), revoked: nil, trial: usedUp, now: now, calendar: cal) == .locked(.trialEnded))
        #expect(!Entitlement.locked(.trialEnded).canDictate)
    }

    @Test func revoked() throws {
        let i = try info()
        let r = list([i.kid])
        #expect(Entitlement.resolve(licence: .success(i), revoked: r, trial: usedUp, now: now, calendar: cal) == .locked(.revoked))
        // Trial still on: the user stays in the trial.
        #expect(Entitlement.resolve(licence: .success(i), revoked: r, trial: TrialClock(), now: now, calendar: cal) == .trial(daysLeft: 7))
    }

    @Test func expiredWithGrace() throws {
        let day: TimeInterval = 86_400
        let i = try info(type: "corporate", exp: now.addingTimeInterval(-13 * day))
        #expect(Entitlement.resolve(licence: .success(i), revoked: nil, trial: usedUp, now: now, calendar: cal) == .licensed(i))
        let old = try info(type: "corporate", exp: now.addingTimeInterval(-15 * day))
        #expect(Entitlement.resolve(licence: .success(old), revoked: nil, trial: usedUp, now: now, calendar: cal) == .locked(.expired))
        #expect(!i.isExpired(now: now) && old.isExpired(now: now))
        #expect(try !info().isExpired(now: now))
        #expect(Entitlement.resolve(licence: .success(old), revoked: nil, trial: TrialClock(), now: now, calendar: cal) == .trial(daysLeft: 7))
        // Revoked wins over expired.
        #expect(Entitlement.resolve(licence: .success(old), revoked: list([old.kid]), trial: usedUp, now: now, calendar: cal) == .locked(.revoked))
    }

    @Test func titlesAndMessages() {
        #expect(LockReason.revoked.message == LicenceText.revoked)
        #expect(LockReason.trialEnded.message.hasPrefix("Dictation is paused until you add a licence."))
    }
}
