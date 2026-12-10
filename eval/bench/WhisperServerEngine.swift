import Foundation
import MebokiVoiceCore

/// Bench only: whisper.cpp through Homebrew's `whisper-server` (PLAN §5.2, the fallback engine). Starts the
/// server with a ggml model file, sends each clip as a WAV over HTTP on 127.0.0.1 and reads the JSON reply.
/// Load time is the time until the server answers.
final class WhisperServerEngine: SpeechEngine, @unchecked Sendable {
    let model: SpeechModel
    let modelFile: URL
    let port = 8178
    private var process: Process?

    init(modelFile: URL) {
        self.modelFile = modelFile
        self.model = SpeechModel(
            id: "whispercpp-" + modelFile.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "ggml-", with: ""),
            name: "whisper.cpp " + modelFile.lastPathComponent, engine: .whisperKit, variant: modelFile.lastPathComponent,
            languages: .whisper99, licence: "MIT", repo: "ggerganov/whisper.cpp", downloadMB: 0, tagline: "")
    }

    var isLoaded: Bool { process?.isRunning == true }
    var isOnDisk: Bool { FileManager.default.fileExists(atPath: modelFile.path) }

    func load(progress: LoadProgress?) async throws {
        if isLoaded { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/whisper-server")
        p.arguments = ["-m", modelFile.path, "--host", "127.0.0.1", "--port", "\(port)", "-l", "auto", "-nt",
                       "-t", "\(max(4, ProcessInfo.processInfo.activeProcessorCount / 2))"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        process = p
        let url = URL(string: "http://127.0.0.1:\(port)/")!
        for _ in 0..<600 {
            if let (_, r) = try? await URLSession.shared.data(from: url), (r as? HTTPURLResponse)?.statusCode != nil { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        throw SpeechEngineError.loadFailed("whisper-server didn't start")
    }

    func transcribe(samples: [Float], language: String?) async throws -> Transcript {
        if !isLoaded { try await load(progress: nil) }
        let boundary = "voicebench\(UInt32.random(in: 0...UInt32.max))"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("response_format", "json")
        field("language", language ?? "auto")
        field("temperature", "0")
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"a.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(Self.wav(samples))
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        var req = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/inference")!)
        req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 600
        let start = Date()
        let (data, _) = try await URLSession.shared.upload(for: req, from: body)
        let elapsed = Date().timeIntervalSince(start)
        let text = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["text"] as? String ?? ""
        return Transcript(text: text.trimmingCharacters(in: .whitespacesAndNewlines), language: language,
                          audioSeconds: Double(samples.count) / speechSampleRate, processingSeconds: elapsed)
    }

    func unload() async {
        process?.terminate()
        process?.waitUntilExit()
        process = nil
    }

    /// 16-bit PCM mono WAV at 16 kHz.
    static func wav(_ samples: [Float]) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        d.append(Data("RIFF".utf8)); u32(36 + bytes); d.append(Data("WAVEfmt ".utf8))
        u32(16); u16(1); u16(1); u32(16_000); u32(32_000); u16(2); u16(16)
        d.append(Data("data".utf8)); u32(bytes)
        for s in samples { u16(UInt16(bitPattern: Int16(max(-1, min(1, s)) * 32_767))) }
        return d
    }
}
