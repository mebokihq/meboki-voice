import Foundation
import Testing
@testable import MebokiVoiceCore

@Suite struct ModelFilesTests {
    @Test func everyCatalogModelIsPinned() {
        for m in Catalog.all where !m.isBuiltIn {
            #expect(!m.files.isEmpty, "\(m.id) has no pinned files")
            for f in m.files {
                #expect(f.sha256.count == 64)
                #expect(f.commit.count == 40)
                #expect(f.bytes > 0)
                #expect(!f.path.hasPrefix("/") && !f.path.contains(".."))
                #expect(f.url.absoluteString.hasPrefix("https://huggingface.co/\(f.repo)/resolve/\(f.commit)/"))
            }
            #expect(Set(m.files.map(\.path)).count == m.files.count)
        }
    }

    @Test func appleSpeechIsBuiltIn() {
        let m = Catalog.appleSpeech
        #expect(m.isBuiltIn && m.files.isEmpty && m.downloadBytes == 0)
        #expect(!m.isInstalled(in: FileManager.default.temporaryDirectory))
        #expect(Catalog.all.filter(\.isBuiltIn) == [m])
        #expect(Catalog.available.contains(m) == Catalog.appleSpeechOSReady)
        #expect(Catalog.available.contains(Catalog.parakeetV3))
        #expect(m.languages.supports("en") && m.languages.supports("ja") && !m.languages.supports("nl"))
        #expect(!Catalog.recommended.isBuiltIn)
    }

    @Test func sizes() {
        #expect(Catalog.parakeetV3.downloadSize == "483 MB")
        #expect(ByteSize.short(1_500_000_000) == "1.5 GB")
        #expect(ByteSize.short(412_000_000_000) == "412 GB")
        #expect(ByteSize.sizeDots(Catalog.parakeetV3.downloadBytes) == 2)
        #expect(ByteSize.sizeDots(Catalog.parakeetUltra.downloadBytes) == 3)
        #expect(ByteSize.sizeDots(Catalog.whisperTurbo.downloadBytes) == 3)
    }

    @Test func installedNeedsEveryFileAtItsSize() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let m = Catalog.parakeetV3
        #expect(!m.isInstalled(in: root))
        for f in m.files {
            let url = root.appendingPathComponent(f.path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            #expect(FileManager.default.createFile(atPath: url.path, contents: nil))
            try FileHandle(forWritingTo: url).truncate(atOffset: UInt64(f.bytes))
        }
        #expect(m.isInstalled(in: root))
        try FileHandle(forWritingTo: root.appendingPathComponent(m.files[0].path)).truncate(atOffset: 1)
        #expect(!m.isInstalled(in: root))
    }
}

@Suite struct SilenceStopTests {
    let loud: Float = 0.1      // −20 dBFS
    let quiet: Float = 0.001   // −60 dBFS

    @Test func waitsForSpeechFirst() {
        var s = SilenceStop(after: 2)
        for _ in 0..<200 { let stop = s.push(rms: quiet, seconds: 0.02); #expect(!stop) }
    }

    @Test func stopsAfterQuietFollowingSpeech() {
        var s = SilenceStop(after: 2)
        _ = s.push(rms: loud, seconds: 0.02)
        var stopped = false
        for i in 0..<100 where s.push(rms: quiet, seconds: 0.02) { stopped = true; #expect(i == 99) }
        #expect(stopped)
    }

    @Test func speechResetsTheCount() {
        var s = SilenceStop(after: 1)
        _ = s.push(rms: loud, seconds: 0.02)
        for _ in 0..<40 { _ = s.push(rms: quiet, seconds: 0.02) }
        _ = s.push(rms: loud, seconds: 0.02)
        for _ in 0..<40 { let stop = s.push(rms: quiet, seconds: 0.02); #expect(!stop) }
    }

    @Test func offNeverStops() {
        var s = SilenceStop(after: 0)
        _ = s.push(rms: loud, seconds: 0.02)
        for _ in 0..<1000 { let stop = s.push(rms: quiet, seconds: 0.02); #expect(!stop) }
    }
}
