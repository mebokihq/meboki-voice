// Adapted from mebokihq/meboki (App/Sources/Meboki/ModelStore.swift): progress, pause and resume with URLSession
// resume data, a SHA-256 check, the disk-space check. A speech model is a set of files (CoreML bundles, vocab,
// config) rather than one GGUF, so they download one after another into a staging folder, each checked against its
// pinned SHA-256, and move into place together when the last one passes.
import CryptoKit
import Foundation
import MebokiVoiceCore
import MebokiVoiceEngines

/// A model download that isn't finished (design_code.md §5.3). No entry means idle: installed or never started.
enum DownloadState: Equatable {
    case downloading(written: Int64, total: Int64)
    case paused(written: Int64, total: Int64)
    /// SHA-256 checks and moving the files into place.
    case verifying
    case failed(String)

    var fraction: Double {
        switch self {
        case .downloading(let w, let t), .paused(let w, let t): t > 0 ? min(1, Double(w) / Double(t)) : 0
        case .verifying: 1
        case .failed: 0
        }
    }

    var percent: Int { Int((fraction * 100).rounded(.down)) }
}

/// Downloads speech models from their pinned Hugging Face commits (`ModelFiles`) into
/// `~/Library/Application Support/Meboki Voice/Models`, laid out as the engines expect. One file at a time per
/// model; several models may download at once. All state lives on the main thread: URLSession delegate callbacks
/// come on the main queue, and only the SHA-256 pass runs in the background. A pause keeps the finished files and
/// the current file's resume data in `Models/.downloads/<model id>/`, so it survives a relaunch.
@MainActor
final class ModelStore: NSObject, ObservableObject, URLSessionDownloadDelegate {
    nonisolated static var root: URL { Engines.defaultModelsRoot }
    nonisolated static var staging: URL { root.appendingPathComponent(".downloads", isDirectory: true) }

    struct Failure: Error, LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Unfinished downloads by model ID.
    @Published private(set) var downloads: [String: DownloadState] = [:]
    /// Bumped when a model appears or goes, so views re-read `isInstalled`.
    @Published private(set) var installedVersion = 0

    /// A download finished: installed (`.success`) or failed. Not called for a pause.
    var onFinish: ((SpeechModel, Result<Void, Error>) -> Void)?

    private var tasks: [String: URLSessionDownloadTask] = [:]
    /// The file each running task fetches.
    private var taskFile: [String: ModelFile] = [:]
    private var pausing: Set<String> = []
    private var resumed: Set<String> = []
    private var lastPublish: [String: Date] = [:]
    private lazy var session = URLSession(configuration: .default, delegate: self, delegateQueue: .main)

    override init() {
        super.init()
        // Paused downloads from an earlier run: staged files or resume data left behind.
        Task { await refreshBuiltIn() }
        for m in Catalog.all where !m.isBuiltIn && !isInstalled(m) {
            let dir = stagingDir(m)
            guard FileManager.default.fileExists(atPath: dir.path) else { continue }
            downloads[m.id] = .paused(written: stagedBytes(m) + resumeBytes(m), total: m.downloadBytes)
        }
    }

    /// Room left free beside a download.
    nonisolated static let spaceMargin: Int64 = 1_000_000_000

    /// Free space on the models folder's volume, counting what the system can purge for important data.
    nonisolated static var freeSpace: Int64? {
        var url = root
        while !FileManager.default.fileExists(atPath: url.path), url.pathComponents.count > 1 {
            url = url.deletingLastPathComponent()
        }
        let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return v?.volumeAvailableCapacityForImportantUsage
    }

    func isInstalled(_ m: SpeechModel) -> Bool {
        _ = installedVersion
        if m.isBuiltIn { return AppleSpeech.canRun && AppleSpeech.hasInstalledLanguage }
        return m.isInstalled(in: Self.root)
    }

    /// Asks macOS again which Apple Speech language packs are installed; views follow when that changed.
    func refreshBuiltIn() async {
        guard Catalog.appleSpeechOSReady, downloads[Catalog.appleSpeech.id] == nil else { return }
        if await AppleSpeech.refresh() { installedVersion += 1 }
    }

    /// Apple Speech: macOS downloads the language pack for the chosen language (or the Mac's) itself. No pause,
    /// no SHA-256: it isn't one of our pinned files.
    private func installBuiltIn(_ m: SpeechModel) {
        guard downloads[m.id] == nil || { if case .failed = downloads[m.id]! { true } else { false } }() else { return }
        guard AppleSpeech.canRun else {
            fail(m, Failure(message: "Apple Speech needs macOS 26 on Apple silicon."))
            return
        }
        downloads[m.id] = .downloading(written: 0, total: 1000)
        Log.write("download: start \(m.id) language pack")
        Task {
            do {
                try await AppleSpeech.install(language: Prefs.language) { fraction, _ in
                    Task { @MainActor in
                        guard case .downloading = self.downloads[m.id] else { return }
                        self.downloads[m.id] = .downloading(written: Int64(fraction * 1000), total: 1000)
                    }
                }
                await AppleSpeech.refresh()
                downloads[m.id] = nil
                installedVersion += 1
                Log.write("download: installed \(m.id) language pack")
                onFinish?(m, .success(()))
            } catch {
                fail(m, error)
            }
        }
    }

    func state(_ m: SpeechModel) -> DownloadState? { downloads[m.id] }

    // MARK: Paths

    private func stagingDir(_ m: SpeechModel) -> URL { Self.staging.appendingPathComponent(m.id, isDirectory: true) }
    private func stagedURL(_ m: SpeechModel, _ f: ModelFile) -> URL { stagingDir(m).appendingPathComponent(f.path) }
    private func resumeURL(_ m: SpeechModel) -> URL { stagingDir(m).appendingPathComponent("resume.data") }

    /// A file is staged once it passed its SHA-256 check (only checked files are moved there).
    private func isStaged(_ m: SpeechModel, _ f: ModelFile) -> Bool {
        let size = (try? FileManager.default.attributesOfItem(atPath: stagedURL(m, f).path)[.size] as? NSNumber)?.int64Value
        return size == f.bytes
    }

    private func stagedBytes(_ m: SpeechModel) -> Int64 {
        m.files.filter { isStaged(m, $0) }.reduce(0) { $0 + $1.bytes }
    }

    private func resumeBytes(_ m: SpeechModel) -> Int64 {
        (try? Data(contentsOf: resumeURL(m))).map(Self.bytesReceived(in:)) ?? 0
    }

    // MARK: Actions

    /// Starts or resumes the download of `m`. Does nothing while it's already running or being checked.
    func download(_ m: SpeechModel) {
        if m.isBuiltIn { installBuiltIn(m); return }
        guard tasks[m.id] == nil, downloads[m.id] != .verifying, !isInstalled(m) else { return }
        let have = stagedBytes(m) + resumeBytes(m)
        let needed = m.downloadBytes - have + Self.spaceMargin
        if let free = Self.freeSpace, free < needed {
            let message = String(format: "Not enough disk space: needs %@, %@ free.",
                                 ByteSize.short(needed), ByteSize.short(free))
            downloads[m.id] = .failed(message)
            Log.write("download: \(m.id) not started: \(message)")
            return
        }
        try? FileManager.default.createDirectory(at: stagingDir(m), withIntermediateDirectories: true)
        Log.write("download: \(have > 0 ? "resume" : "start") \(m.id)")
        next(m)
    }

    /// Fetches the next file that isn't staged yet, or finishes when all are.
    private func next(_ m: SpeechModel) {
        guard let f = m.files.first(where: { !isStaged(m, $0) }) else {
            install(m)
            return
        }
        let data = try? Data(contentsOf: resumeURL(m))
        try? FileManager.default.removeItem(at: resumeURL(m))
        let task = data.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: f.url)
        if data != nil { resumed.insert(m.id) } else { resumed.remove(m.id) }
        task.taskDescription = m.id
        tasks[m.id] = task
        taskFile[m.id] = f
        downloads[m.id] = .downloading(written: stagedBytes(m) + (data.map(Self.bytesReceived(in:)) ?? 0),
                                       total: m.downloadBytes)
        task.resume()
    }

    /// Pauses a running download; finished files and the current file's resume data stay.
    func pause(_ m: SpeechModel) {
        guard !m.isBuiltIn, let task = tasks[m.id], case .downloading(let w, let t) = downloads[m.id] else { return }
        pausing.insert(m.id)
        tasks[m.id] = nil
        downloads[m.id] = .paused(written: w, total: t)
        Log.write("download: pause \(m.id)")
        task.cancel(byProducingResumeData: { [weak self] data in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.tasks[m.id] == nil else { return }
                    if let data { try? data.write(to: self.resumeURL(m), options: .atomic) }
                    if data == nil, case .paused = self.downloads[m.id] {
                        self.downloads[m.id] = .paused(written: self.stagedBytes(m), total: m.downloadBytes)
                    }
                }
            }
        })
    }

    /// Discards a paused or failed download (its staged files), or deletes an installed model's files. Refuses
    /// while it downloads or is checked. The caller makes sure it isn't the model in use.
    func delete(_ m: SpeechModel) throws {
        if m.isBuiltIn {
            // Language packs belong to macOS; only a failed attempt is cleared.
            if case .failed = downloads[m.id] { downloads[m.id] = nil; return }
            throw Failure(message: "Apple Speech is part of macOS.")
        }
        switch downloads[m.id] {
        case .downloading, .verifying:
            throw Failure(message: "\(m.shortName) is still downloading.")
        default:
            break
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: stagingDir(m).path) { try fm.removeItem(at: stagingDir(m)) }
        for f in m.files {
            let url = Self.root.appendingPathComponent(f.path)
            if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
            pruneEmptyFolders(from: url.deletingLastPathComponent(), upTo: Self.root)
        }
        downloads[m.id] = nil
        installedVersion += 1
        Log.write("model: deleted \(m.id)")
    }

    private func pruneEmptyFolders(from dir: URL, upTo root: URL) {
        let fm = FileManager.default
        var d = dir.standardizedFileURL
        let stop = root.standardizedFileURL.path
        while d.path.hasPrefix(stop + "/"),
              let items = try? fm.contentsOfDirectory(atPath: d.path),
              items.allSatisfy({ $0 == ".DS_Store" }) {
            try? fm.removeItem(at: d)
            d = d.deletingLastPathComponent()
        }
    }

    // MARK: Finishing

    /// Every file is staged and checked: move them into place.
    private func install(_ m: SpeechModel) {
        downloads[m.id] = .verifying
        let files = m.files
        let staging = stagingDir(m)
        DispatchQueue.global(qos: .utility).async {
            let result: Result<Void, Error>
            do {
                let fm = FileManager.default
                for f in files {
                    let dest = Self.root.appendingPathComponent(f.path)
                    try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
                    try fm.moveItem(at: staging.appendingPathComponent(f.path), to: dest)
                }
                try? fm.removeItem(at: staging)
                result = .success(())
            } catch {
                result = .failure(error)
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    switch result {
                    case .success:
                        self.downloads[m.id] = nil
                        self.installedVersion += 1
                        Log.write("download: installed \(m.id)")
                        self.onFinish?(m, result)
                    case .failure(let e):
                        self.fail(m, e)
                    }
                }
            }
        }
    }

    // MARK: URLSessionDownloadDelegate (main queue)

    nonisolated func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                                totalBytesWritten: Int64, totalBytesExpectedToWrite _: Int64) {
        MainActor.assumeIsolated {
            guard let id = downloadTask.taskDescription, tasks[id] === downloadTask,
                  let m = Catalog.model(id: id) else { return }
            let now = Date()
            if let last = lastPublish[id], now.timeIntervalSince(last) < 0.1 { return }
            lastPublish[id] = now
            downloads[id] = .downloading(written: stagedBytes(m) + totalBytesWritten, total: m.downloadBytes)
        }
    }

    nonisolated func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask,
                                didFinishDownloadingTo location: URL) {
        MainActor.assumeIsolated {
            guard let id = downloadTask.taskDescription, tasks[id] === downloadTask,
                  let m = Catalog.model(id: id), let f = taskFile[id] else { return }
            tasks[id] = nil
            if let http = downloadTask.response as? HTTPURLResponse, http.statusCode != 200, http.statusCode != 206 {
                fail(m, Failure(message: "Download failed with HTTP \(http.statusCode)."))
                return
            }
            // The temp file is deleted when this method returns: move it now (same volume, fast).
            let partial = stagingDir(m).appendingPathComponent(".partial")
            try? FileManager.default.removeItem(at: partial)
            do {
                try FileManager.default.moveItem(at: location, to: partial)
            } catch {
                fail(m, error)
                return
            }
            let dest = stagedURL(m, f)
            // Checking a big file takes a moment: keep the bar where it is, a task-less "downloading" state.
            DispatchQueue.global(qos: .utility).async {
                let result: Result<Void, Error>
                do {
                    let sum = try Self.sha256(of: partial)
                    guard sum == f.sha256 else {
                        try? FileManager.default.removeItem(at: partial)
                        throw Failure(message: "Checksum mismatch for \(f.source). The file was deleted; try again.")
                    }
                    try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? FileManager.default.removeItem(at: dest)
                    try FileManager.default.moveItem(at: partial, to: dest)
                    result = .success(())
                } catch {
                    result = .failure(error)
                }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        switch result {
                        case .success:
                            // Paused meanwhile: stay paused with this file kept.
                            if case .paused = self.downloads[m.id] {
                                self.downloads[m.id] = .paused(written: self.stagedBytes(m), total: m.downloadBytes)
                                return
                            }
                            guard self.downloads[m.id] != nil else { return }  // cancelled
                            self.next(m)
                        case .failure(let e):
                            self.fail(m, e)
                        }
                    }
                }
            }
        }
    }

    nonisolated func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        MainActor.assumeIsolated {
            guard let error, let id = task.taskDescription, let m = Catalog.model(id: id) else { return }
            if pausing.remove(id) != nil { return }
            guard tasks[id] === task else { return }
            tasks[id] = nil
            if let data = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
                try? data.write(to: resumeURL(m), options: .atomic)
            } else if resumed.remove(id) != nil {
                // The partial file of an old pause is gone: fetch this file again from its start.
                Log.write("download: resume of \(m.id) failed (\(error.localizedDescription)); restarting the file")
                try? FileManager.default.removeItem(at: resumeURL(m))
                next(m)
                return
            }
            fail(m, error)
        }
    }

    private func fail(_ m: SpeechModel, _ error: Error) {
        tasks[m.id] = nil
        downloads[m.id] = .failed(error.localizedDescription)
        Log.write("download: \(m.id) failed: \(error.localizedDescription)")
        onFinish?(m, .failure(error))
    }

    // MARK: Helpers

    nonisolated static func bytesReceived(in resumeData: Data) -> Int64 {
        let plist = try? PropertyListSerialization.propertyList(from: resumeData, format: nil) as? [String: Any]
        return (plist?["NSURLSessionResumeBytesReceived"] as? NSNumber)?.int64Value ?? 0
    }

    nonisolated static func sha256(of url: URL) throws -> String {
        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }
        var h = SHA256()
        while let d = try fh.read(upToCount: 8 << 20), !d.isEmpty { h.update(data: d) }
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
