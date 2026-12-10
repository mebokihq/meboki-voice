import Foundation
import Testing
@testable import MebokiVoiceCore

@Suite struct HistoryTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func entry(_ text: String, ago: TimeInterval, app: String? = nil) -> HistoryEntry {
        HistoryEntry(date: now.addingTimeInterval(-ago), text: text, words: 1, seconds: 1, appName: app)
    }

    @Test func foreverKeepsEverything() {
        let all = [entry("a", ago: 10), entry("b", ago: 400 * 86_400)]
        let r = History.prune(all, keep: .forever, now: now)
        #expect(r.kept == all)
        #expect(r.expired.isEmpty)
    }

    @Test func retentionDropsOlderEntries() {
        let fresh = entry("fresh", ago: 3600)
        let twoDays = entry("two days", ago: 2 * 86_400)
        let tenDays = entry("ten days", ago: 10 * 86_400)
        let all = [fresh, twoDays, tenDays]
        #expect(History.prune(all, keep: .day, now: now).kept == [fresh])
        #expect(History.prune(all, keep: .week, now: now).kept == [fresh, twoDays])
        #expect(History.prune(all, keep: .week, now: now).expired == [tenDays])
        #expect(History.prune(all, keep: .month, now: now).kept == all)
    }

    @Test func offKeepsNothing() {
        let all = [entry("a", ago: 1), entry("b", ago: 60)]
        let r = History.prune(all, keep: .off, now: now)
        #expect(r.kept.isEmpty)
        #expect(r.expired == all)
        #expect(!HistoryKeep.off.saves)
        #expect(HistoryKeep.default == .forever)
    }

    @Test func searchMatchesEveryWordInTextOrApp() {
        let a = entry("Book the train for Friday", ago: 1, app: "Mail")
        let b = entry("Café at nine", ago: 2, app: "Notes")
        let all = [a, b]
        #expect(History.search(all, "") == all)
        #expect(History.search(all, "  train  friday ") == [a])
        #expect(History.search(all, "cafe") == [b])
        #expect(History.search(all, "notes nine") == [b])
        #expect(History.search(all, "train notes").isEmpty)
    }

    @Test func groupsByDayNewestFirst() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let morning = cal.startOfDay(for: now).addingTimeInterval(3600)
        let e1 = HistoryEntry(date: morning, text: "1", words: 1, seconds: 1)
        let e2 = HistoryEntry(date: morning.addingTimeInterval(60), text: "2", words: 1, seconds: 1)
        let e3 = HistoryEntry(date: morning.addingTimeInterval(-86_400), text: "3", words: 1, seconds: 1)
        let days = History.byDay([e1, e3, e2], calendar: cal)
        #expect(days.count == 2)
        #expect(days[0].entries.map(\.text) == ["2", "1"])
        #expect(days[1].entries.map(\.text) == ["3"])
        #expect(History.dayTitle(days[0].day, now: morning, calendar: cal) == "Today")
        #expect(History.dayTitle(days[1].day, now: morning, calendar: cal) == "Yesterday")
        let older = History.dayTitle(morning.addingTimeInterval(-5 * 86_400), now: morning, calendar: cal,
                                     locale: Locale(identifier: "en_GB"))
        #expect(older.contains("January"))
    }

    @Test func labels() {
        #expect(History.countTitle(1) == "1 dictation")
        #expect(History.countTitle(3) == "3 dictations")
        #expect(History.clock(4.9) == "0:04")
        #expect(History.clock(62) == "1:02")
        #expect(HistoryKeep.week.privacyPill == "Kept 7 days")
        #expect(HistoryKeep.forever.privacyPill == "Kept until deleted")
    }

    @Test func entriesRoundTripAsJSON() throws {
        let e = HistoryEntry(date: now, text: "Hello", words: 1, seconds: 1.5, appName: "Mail", appBundleID: "com.apple.mail",
                             modelID: "parakeet", audioFile: "x.m4a", bars: [0, 0.5, 1])
        let data = try JSONEncoder().encode([e])
        #expect(try JSONDecoder().decode([HistoryEntry].self, from: data) == [e])
    }

    @Test func waveformScalesToTheLoudestSlice() {
        let quiet = [Float](repeating: 0, count: 1600)
        let loud = (0..<1600).map { i in Float(sin(Double(i) / 3) * 0.2) }
        let bars = Waveform.bars(quiet + loud, count: 4)
        #expect(bars.count == 4)
        #expect(bars[0] == 0 && bars[1] == 0)
        #expect(bars.max() == 1)
        #expect(Waveform.bars([], count: 44) == Array(repeating: 0, count: 44))
        #expect(Waveform.bars(quiet, count: 8).allSatisfy { $0 == 0 })
        #expect(Waveform.bars([0.5, 0.5], count: 5).count == 5)
    }
}
