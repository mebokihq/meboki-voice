// voice-bench: transcribes the eval test set with one model and records accuracy, speed and memory
// (PLAN §5.3, eval/README.md). Run one model per process so load and memory numbers don't mix.
//
//   voice-bench list
//   voice-bench run --model <id> [--manifest eval/testset/manifest.jsonl] [--out eval/results/<date>]
//                   [--sets librispeech-clean,fleurs-de] [--limit N] [--lang auto|clip] [--models-root DIR]
import Foundation
import MebokiVoiceCore
import MebokiVoiceEngines

struct Clip: Codable {
    let id: String
    let audio: String
    let lang: String
    let ref: String
    let set: String
    let seconds: Double
}

struct ClipResult: Codable {
    let id: String
    let set: String
    let lang: String
    let seconds: Double
    let ref: String
    let hyp: String
    let detectedLanguage: String?
    let latencySeconds: Double
    let errors: WordErrors
    /// The text the app would insert: near-silence gate, `HallucinationFilter`, `TextCleanup` (default
    /// Settings, the clip's language when `--lang clip`, else the engine's).
    let clean: String
    let cleanErrors: WordErrors
    let error: String?
}

struct SetScore: Codable {
    let clips: Int
    let wer: Double
    let errors: WordErrors
    /// WER of the cleaned text.
    let cleanWer: Double
    /// Clips whose transcript has any of . , ? ! (punctuation kept).
    let punctuatedShare: Double
    /// Clips whose transcript starts with a capital letter.
    let capitalizedShare: Double
}

struct LatencyBucket: Codable {
    let clips: Int
    let p50: Double
    let p95: Double
    let realTimeFactor: Double
}

struct Summary: Codable {
    let model: String
    let engine: String
    let variant: String
    let date: String
    let machine: String
    let memoryGB: Int
    let os: String
    let languageMode: String
    let modelWasOnDisk: Bool
    let firstLoadSeconds: Double
    let reloadSeconds: Double
    let downloadMB: Double
    let peakMemoryMB: Double
    let sets: [String: SetScore]
    let latency: [String: LatencyBucket]
    /// Silence clips that produced any text (hallucinations).
    let silenceWithText: Int
    let silenceClips: Int
    /// Silence clips that still give text after the clean-up (what the app would insert).
    let silenceWithTextClean: Int
}

func sysctlString(_ name: String) -> String {
    var size = 0
    sysctlbyname(name, nil, &size, nil, 0)
    var buf = [CChar](repeating: 0, count: size)
    sysctlbyname(name, &buf, &size, nil, 0)
    return String(cString: buf)
}

func folderMB(_ url: URL) -> Double {
    let fm = FileManager.default
    if let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? UInt64,
       (try? fm.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeRegular {
        return Double(size) / 1_048_576
    }
    guard let paths = fm.subpaths(atPath: url.path) else { return 0 }
    var total: UInt64 = 0
    for p in paths {
        let attrs = try? fm.attributesOfItem(atPath: url.appendingPathComponent(p).path)
        if attrs?[.type] as? FileAttributeType == .typeRegular { total += (attrs?[.size] as? UInt64) ?? 0 }
    }
    return Double(total) / 1_048_576
}

func percentile(_ values: [Double], _ p: Double) -> Double {
    guard !values.isEmpty else { return 0 }
    let s = values.sorted()
    let rank = p * Double(s.count - 1)
    let lo = Int(rank.rounded(.down)), hi = Int(rank.rounded(.up))
    return s[lo] + (s[hi] - s[lo]) * (rank - Double(lo))
}

func bucket(_ seconds: Double) -> String {
    switch seconds {
    case ..<6: return "03s"
    case ..<18: return "10s"
    case ..<50: return "30s"
    default: return "90s"
    }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

var args = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

let command = args.first ?? "help"
switch command {
case "list":
    for m in Catalog.all { print("\(m.id)\t\(m.engine.rawValue)\t\(m.variant)\t\(m.languages.count) languages") }
    exit(0)
case "clean":
    // Cleans text lines from stdin with the default Settings (no audio): checks TextCleanup on real transcripts.
    let lang = option("--lang")
    while let line = readLine() {
        print(TextCleanup.clean(line, options: CleanupOptions(language: lang)))
    }
    exit(0)
case "run":
    break
default:
    print("usage: voice-bench list | clean [--lang xx] < lines | run --model <id> [--manifest FILE] [--out DIR] [--sets a,b] [--limit N] [--lang auto|clip]")
    exit(command == "help" ? 0 : 2)
}

// --ggml FILE benches whisper.cpp (Homebrew's whisper-server) with that model file instead of a catalog model.
let ggml = option("--ggml").map { URL(fileURLWithPath: $0) }
guard let model = ggml.map({ WhisperServerEngine(modelFile: $0).model })
        ?? option("--model").flatMap(Catalog.model(id:)) else {
    fail("--model must be one of: \(Catalog.all.map(\.id).joined(separator: ", ")), or pass --ggml FILE")
}
let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let manifestURL = URL(fileURLWithPath: option("--manifest") ?? "eval/testset/manifest.jsonl", relativeTo: cwd)
let day = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
let outDir = URL(fileURLWithPath: option("--out") ?? "eval/results/\(day)", relativeTo: cwd)
let langMode = option("--lang") ?? "auto"
let limit = option("--limit").flatMap(Int.init)
let setFilter = option("--sets").map { Set($0.split(separator: ",").map(String.init)) }
let modelsRoot = option("--models-root").map { URL(fileURLWithPath: $0) } ?? Engines.defaultModelsRoot

guard let manifestText = try? String(contentsOf: manifestURL, encoding: .utf8) else {
    fail("No manifest at \(manifestURL.path). Run eval/testset/fetch.py first.")
}
var clips = manifestText.split(separator: "\n").compactMap { try? JSONDecoder().decode(Clip.self, from: Data($0.utf8)) }
if let setFilter { clips = clips.filter { setFilter.contains($0.set) } }
// Clips in a language the model can't do are skipped (Parakeet: 25 European languages).
clips = clips.filter { $0.lang.isEmpty || model.languages.supports($0.lang) }
if let limit { clips = Array(clips.prefix(limit)) }
guard !clips.isEmpty else { fail("No clips to run.") }

let engine: any SpeechEngine = ggml.map { WhisperServerEngine(modelFile: $0) } ?? Engines.make(model, modelsRoot: modelsRoot)
let modelFolder: URL = {
    if let p = engine as? ParakeetEngine { return p.directory }
    if let g = engine as? WhisperServerEngine { return g.modelFile }
    if let w = engine as? WhisperKitEngine { return w.folder }
    return modelsRoot
}()
let wasOnDisk = engine.isOnDisk

print("\(model.name): loading (\(wasOnDisk ? "on disk" : "downloading"))…")
var lastShown = -1
let t0 = Date()
do {
    try await engine.load { fraction, phase in
        let pct = Int(fraction * 100)
        if pct / 10 != lastShown / 10 { lastShown = pct; print("  \(phase) \(pct)%") }
    }
} catch { fail("Load failed: \(error)") }
let firstLoad = Date().timeIntervalSince(t0)
await engine.unload()
let t1 = Date()
do { try await engine.load(progress: nil) } catch { fail("Reload failed: \(error)") }
let reload = Date().timeIntervalSince(t1)
print(String(format: "  first load %.1f s, reload %.1f s", firstLoad, reload))

// One warm-up pass so the first clip doesn't pay for CoreML's first prediction.
let base = manifestURL.deletingLastPathComponent()
if let warm = try? AudioFileReader.samples(of: URL(fileURLWithPath: clips[0].audio, relativeTo: base)) {
    _ = try? await engine.transcribe(samples: warm, language: nil)
}

try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
let clipsURL = outDir.appendingPathComponent("\(model.id).\(langMode).jsonl")
FileManager.default.createFile(atPath: clipsURL.path, contents: nil)
let clipsHandle = try FileHandle(forWritingTo: clipsURL)
let enc = JSONEncoder()
enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]

var results: [ClipResult] = []
for (n, clip) in clips.enumerated() {
    let url = URL(fileURLWithPath: clip.audio, relativeTo: base)
    var hyp = "", detected: String? = nil, latency = 0.0, err: String? = nil, clean = ""
    do {
        let samples = try AudioFileReader.samples(of: url)
        defer {
            let lang = langMode == "clip" && !clip.lang.isEmpty ? clip.lang : detected
            clean = AudioLevel.isNearSilent(samples) ? ""
                : TextCleanup.process(hyp, samples: samples, options: CleanupOptions(language: lang))
        }
        let start = Date()
        let t = try await engine.transcribe(samples: samples, language: langMode == "clip" && !clip.lang.isEmpty ? clip.lang : nil)
        latency = Date().timeIntervalSince(start)
        hyp = t.text
        detected = t.language
    } catch { err = "\(error)" }
    let e = WordErrorRate.compute(reference: clip.ref, hypothesis: hyp, language: clip.lang.isEmpty ? "en" : clip.lang)
    let ce = WordErrorRate.compute(reference: clip.ref, hypothesis: clean, language: clip.lang.isEmpty ? "en" : clip.lang)
    let r = ClipResult(id: clip.id, set: clip.set, lang: clip.lang, seconds: clip.seconds, ref: clip.ref, hyp: hyp,
                       detectedLanguage: detected, latencySeconds: latency, errors: e, clean: clean, cleanErrors: ce,
                       error: err)
    results.append(r)
    clipsHandle.write(try enc.encode(r) + Data("\n".utf8))
    print(String(format: "  [%3d/%d] %-28@ %5.1fs → %5.2fs  WER %5.1f%%  %@", n + 1, clips.count, clip.id as NSString,
                 clip.seconds, latency, e.rate * 100, String(hyp.prefix(60)) as NSString))
}
try clipsHandle.close()

var sets: [String: SetScore] = [:]
for (name, rs) in Dictionary(grouping: results.filter { $0.set != "silence" }, by: \.set) {
    let total = rs.map(\.errors).reduce(WordErrors(), +)
    let punct = rs.filter { $0.hyp.contains { ".,?!".contains($0) } }.count
    let caps = rs.filter { $0.hyp.first?.isUppercase == true }.count
    sets[name] = SetScore(clips: rs.count, wer: total.rate, errors: total,
                          cleanWer: rs.map(\.cleanErrors).reduce(WordErrors(), +).rate,
                          punctuatedShare: Double(punct) / Double(rs.count),
                          capitalizedShare: Double(caps) / Double(rs.count))
}
var latency: [String: LatencyBucket] = [:]
for (name, rs) in Dictionary(grouping: results.filter { $0.error == nil }, by: { bucket($0.seconds) }) {
    let l = rs.map(\.latencySeconds)
    latency[name] = LatencyBucket(clips: rs.count, p50: percentile(l, 0.5), p95: percentile(l, 0.95),
                                  realTimeFactor: rs.map(\.seconds).reduce(0, +) / max(l.reduce(0, +), 0.0001))
}
let silence = results.filter { $0.set == "silence" }
let summary = Summary(
    model: model.id, engine: ggml == nil ? model.engine.rawValue : "whisper.cpp", variant: model.variant,
    date: ISO8601DateFormatter().string(from: Date()),
    machine: "\(sysctlString("hw.model")) \(sysctlString("machdep.cpu.brand_string"))",
    memoryGB: Int(ProcessInfo.processInfo.physicalMemory / 1_073_741_824),
    os: ProcessInfo.processInfo.operatingSystemVersionString, languageMode: langMode,
    modelWasOnDisk: wasOnDisk, firstLoadSeconds: firstLoad, reloadSeconds: reload,
    downloadMB: folderMB(modelFolder), peakMemoryMB: MemoryFootprint.read()?.peakMB ?? 0,
    sets: sets, latency: latency,
    silenceWithText: silence.filter { !$0.hyp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count,
    silenceClips: silence.count,
    silenceWithTextClean: silence.filter { !$0.clean.isEmpty }.count)
enc.outputFormatting.insert(.prettyPrinted)
try enc.encode(summary).write(to: outDir.appendingPathComponent("\(model.id).\(langMode).summary.json"))

print("\nSet                  clips    WER  clean   punct  caps")
for (name, s) in sets.sorted(by: { $0.key < $1.key }) {
    print(String(format: "%-20@ %5d  %5.1f%%  %5.1f%%  %4.0f%%  %4.0f%%", name as NSString, s.clips, s.wer * 100,
                 s.cleanWer * 100, s.punctuatedShare * 100, s.capitalizedShare * 100))
}
print("\nLength  clips   p50     p95     ×real time")
for (name, b) in latency.sorted(by: { $0.key < $1.key }) {
    print(String(format: "%@    %5d  %5.2fs  %5.2fs  %6.0f×", name as NSString, b.clips, b.p50, b.p95, b.realTimeFactor))
}
await engine.unload()
print(String(format: "\nSilence clips with text: %d of %d (%d after clean-up). Peak memory %.0f MB. Model folder %.0f MB.",
             summary.silenceWithText, summary.silenceClips, summary.silenceWithTextClean, summary.peakMemoryMB, summary.downloadMB))
