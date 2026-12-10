import AppKit
import AVFoundation
import Combine
import MebokiVoiceCore

/// Saved dictations (PLAN V6, D2: audio and text, on this Mac only, kept until deleted unless Settings › History
/// says otherwise). Lives in `~/Library/Application Support/Meboki Voice/History/`: `history.json` (the entries,
/// newest first) and one AAC file per recording in `audio/`. Deleting an entry deletes its file; retention deletes
/// both. Nothing here is logged but counts.
@MainActor
final class HistoryStore: ObservableObject {
    /// Newest first.
    @Published private(set) var entries: [HistoryEntry] = []

    let root: URL
    var audioDir: URL { root.appendingPathComponent("audio", isDirectory: true) }
    private var indexURL: URL { root.appendingPathComponent("history.json") }
    /// Writes the index and the audio files off the main thread, in order.
    private let io = DispatchQueue(label: "voice.history", qos: .utility)

    nonisolated static var defaultRoot: URL {
        if let dir = ProcessInfo.processInfo.environment["MEBOKI_VOICE_HISTORY_DIR"] {
            return URL(fileURLWithPath: dir, isDirectory: true)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Meboki Voice/History", isDirectory: true)
    }

    init(root: URL = HistoryStore.defaultRoot) {
        self.root = root
    }

    /// Reads the index and drops what the Keep setting no longer allows.
    func load() {
        if let data = try? Data(contentsOf: indexURL),
           let list = try? JSONDecoder.history.decode([HistoryEntry].self, from: data) {
            entries = list.sorted { $0.date > $1.date }
        }
        prune()
        removeOrphanAudio()
    }

    func entry(_ id: UUID) -> HistoryEntry? { entries.first { $0.id == id } }

    func audioURL(_ e: HistoryEntry) -> URL? {
        guard let f = e.audioFile else { return nil }
        let url = audioDir.appendingPathComponent(f)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Saves a dictation (Keep ≠ Off). The recording is written as AAC in the background.
    func add(text: String, samples: [Float], app: NSRunningApplication?, modelID: String) {
        let keep = Prefs.historyKeep
        guard keep.saves else { return }
        let id = UUID()
        let file = "\(id.uuidString).m4a"
        let e = HistoryEntry(id: id, date: Date(), text: text, words: InsertText.wordCount(text),
                             seconds: Double(samples.count) / speechSampleRate, appName: app?.localizedName,
                             appBundleID: app?.bundleIdentifier, modelID: modelID, audioFile: file,
                             bars: Waveform.bars(samples))
        entries.insert(e, at: 0)
        let url = audioDir.appendingPathComponent(file)
        let dir = audioDir
        io.async { [weak self] in
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try AudioFileWriter.writeAAC(samples, to: url)
            } catch {
                Log.write("history: couldn't save the recording: \(error)")
                DispatchQueue.main.async {
                    guard let self, let i = self.entries.firstIndex(where: { $0.id == id }) else { return }
                    self.entries[i].audioFile = nil
                    self.save()
                }
            }
        }
        prune()
        save()
        Log.write("history: saved \(e.words) words, \(String(format: "%.1f", e.seconds)) s; \(entries.count) entries")
    }

    func delete(_ id: UUID) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        let e = entries.remove(at: i)
        removeAudio(of: [e])
        save()
    }

    /// Deletes every entry and recording.
    func clearAll() {
        let n = entries.count
        entries = []
        let root = self.root
        io.async {
            try? FileManager.default.removeItem(at: root.appendingPathComponent("audio", isDirectory: true))
            try? FileManager.default.removeItem(at: root.appendingPathComponent("history.json"))
        }
        Log.write("history: cleared \(n) entries")
    }

    /// How many entries `keep` would delete now.
    func wouldExpire(under keep: HistoryKeep) -> Int { History.prune(entries, keep: keep).expired.count }

    /// Drops entries older than the Keep setting, with their recordings.
    func prune(now: Date = Date()) {
        let r = History.prune(entries, keep: Prefs.historyKeep, now: now)
        guard !r.expired.isEmpty else { return }
        if r.kept.isEmpty {
            clearAll()
            return
        }
        entries = r.kept
        removeAudio(of: r.expired)
        save()
        Log.write("history: \(r.expired.count) older entries deleted (keep \(Prefs.historyKeep.rawValue))")
    }

    // MARK: Files

    private func save() {
        let data = try? JSONEncoder.history.encode(entries)
        let url = indexURL
        let root = self.root
        io.async {
            guard let data else { return }
            do {
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
            } catch {
                Log.write("history: couldn't write the index: \(error)")
            }
        }
    }

    private func removeAudio(of list: [HistoryEntry]) {
        let urls = list.compactMap { $0.audioFile }.map { audioDir.appendingPathComponent($0) }
        guard !urls.isEmpty else { return }
        io.async { for u in urls { try? FileManager.default.removeItem(at: u) } }
    }

    /// Recordings without an entry (a crash between the two writes) go too.
    private func removeOrphanAudio() {
        let known = Set(entries.compactMap(\.audioFile))
        let dir = audioDir
        io.async {
            let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            for f in files where !known.contains(f) {
                try? FileManager.default.removeItem(at: dir.appendingPathComponent(f))
            }
        }
    }

    #if DEBUG
    /// Demo entries for `--settings-demo history` (memory only).
    func seedForDemo(_ list: [HistoryEntry]) { entries = list.sorted { $0.date > $1.date } }
    #endif
}

extension JSONEncoder {
    static var history: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }
}

extension JSONDecoder {
    static var history: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}

/// Writes 16 kHz mono samples as an AAC `.m4a` (about 4 KB a second).
enum AudioFileWriter {
    static func writeAAC(_ samples: [Float], to url: URL) throws {
        let pcm = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: speechSampleRate, channels: 1,
                                interleaved: false)!
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: speechSampleRate,
                                       AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let chunk = 16_000
        var start = 0
        while start < samples.count {
            let n = min(chunk, samples.count - start)
            guard let buf = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: AVAudioFrameCount(n)) else { break }
            buf.frameLength = AVAudioFrameCount(n)
            samples.withUnsafeBufferPointer { src in
                buf.floatChannelData![0].update(from: src.baseAddress! + start, count: n)
            }
            try file.write(from: buf)
            start += n
        }
    }
}
