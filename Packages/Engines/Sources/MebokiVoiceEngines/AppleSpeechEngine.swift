import AVFAudio
import Foundation
import MebokiVoiceCore
import Speech

/// Apple's on-device speech model (`SpeechAnalyzer` + `SpeechTranscriber`, macOS 26+; PLAN D6): its availability,
/// the language packs macOS installs for it, and audio conversion. Everything that touches the macOS 26 API is
/// behind `#available`, so the app still runs on macOS 14 and 15 (where the row says it needs macOS 26).
///
/// There are no pinned files: macOS downloads and keeps a language pack per locale (`AssetInventory`), outside the
/// models folder. Audio never leaves the Mac.
public enum AppleSpeech {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var installedCodes: Set<String> = []

    /// macOS 26 or later and a Mac that runs `SpeechTranscriber`.
    public static var canRun: Bool {
        if #available(macOS 26, *) { return SpeechTranscriber.isAvailable }
        return false
    }

    /// Some language pack was installed at the last `refresh()`.
    public static var hasInstalledLanguage: Bool { lock.withLock { !installedCodes.isEmpty } }

    /// The pack for `code` (ISO 639-1) was installed at the last `refresh()`.
    public static func isInstalled(_ code: String) -> Bool { lock.withLock { installedCodes.contains(code) } }

    /// The language a dictation uses: the chosen one, or the Mac's own (Apple's model doesn't detect languages).
    public static func languageCode(_ code: String?) -> String {
        code ?? Locale.current.language.languageCode?.identifier ?? "en"
    }

    /// Asks macOS which language packs are installed. Returns true when the answer changed.
    @discardableResult
    public static func refresh() async -> Bool {
        var codes: Set<String> = []
        if #available(macOS 26, *), SpeechTranscriber.isAvailable {
            codes = Set(await SpeechTranscriber.installedLocales.compactMap { $0.language.languageCode?.identifier })
        }
        return lock.withLock {
            defer { installedCodes = codes }
            return installedCodes != codes
        }
    }

    /// Has macOS download and install the language pack for `language` (nil: the Mac's language), reporting
    /// progress. Returns at once when it's already installed.
    public static func install(language: String?, progress: LoadProgress?) async throws {
        guard #available(macOS 26, *) else { throw SpeechEngineError.loadFailed("Apple Speech needs macOS 26.") }
        let locale = try await locale(for: language)
        try await ensureInstalled(locale, progress: progress)
    }

    // MARK: macOS 26

    /// The locale `SpeechTranscriber` supports for `code`. With no code, or the Mac's own language, the Mac's region
    /// is kept (English (UK) rather than English (US)).
    @available(macOS 26, *)
    static func locale(for code: String?) async throws -> Locale {
        guard SpeechTranscriber.isAvailable else {
            throw SpeechEngineError.loadFailed("Apple Speech isn't available on this Mac.")
        }
        let current = Locale.current
        let wanted = code.map { $0 == current.language.languageCode?.identifier ? current : Locale(identifier: $0) } ?? current
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) else {
            throw SpeechEngineError.unsupportedLanguage(languageCode(code))
        }
        return locale
    }

    @available(macOS 26, *)
    static func ensureInstalled(_ locale: Locale, progress: LoadProgress?) async throws {
        let module = SpeechTranscriber(locale: locale, preset: .transcription)
        if await AssetInventory.status(forModules: [module]) == .installed { return }
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            let watch = progress.map { report in
                Task {
                    while !Task.isCancelled {
                        report(request.progress.fractionCompleted, "Downloading")
                        try? await Task.sleep(nanoseconds: 200_000_000)
                    }
                }
            }
            defer { watch?.cancel() }
            try await request.downloadAndInstall()
            progress?(1, "Downloading")
        }
        await refresh()
    }

    /// 16 kHz mono samples as a buffer in `format` (the one the analyzer asks for).
    static func buffer(_ samples: [Float], in format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        guard let source = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: speechSampleRate, channels: 1,
                                         interleaved: false),
              let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = input.floatChannelData?[0]
        else { throw SpeechEngineError.loadFailed("Couldn't prepare the audio.") }
        input.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        if format == source { return input }

        guard let converter = AVAudioConverter(from: source, to: format),
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity:
                  AVAudioFrameCount(Double(samples.count) * format.sampleRate / speechSampleRate) + 1024)
        else { throw SpeechEngineError.loadFailed("Couldn't convert the audio.") }
        var given = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if given {
                inputStatus.pointee = .endOfStream
                return nil
            }
            given = true
            inputStatus.pointee = .haveData
            return input
        }
        if status == .error { throw SpeechEngineError.loadFailed(error?.localizedDescription ?? "Couldn't convert the audio.") }
        return output
    }

    /// Joins the transcriber's finished phrases. Phrases in spaced languages get one space between them when they
    /// don't bring their own; Chinese and Japanese are joined as they are.
    static func join(_ parts: [String], language: String) -> String {
        let unspaced: Set<String> = ["ja", "zh", "yue"]
        var text = ""
        for part in parts where !part.isEmpty {
            if !text.isEmpty, !unspaced.contains(language),
               text.last?.isWhitespace == false, part.first?.isWhitespace == false {
                text += " "
            }
            text += part
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// `SpeechTranscriber` behind `SpeechEngine`. A new analyzer per dictation; the model stays in memory for the
/// process (`modelRetention: .processLifetime`) until `unload`.
public actor AppleSpeechEngine: SpeechEngine {
    public nonisolated let model: SpeechModel
    /// The language prepared by `load` (warm), nil when unloaded.
    private var warm: String?

    public init(model: SpeechModel) {
        precondition(model.engine == .apple)
        self.model = model
    }

    public var isLoaded: Bool { warm != nil }

    /// macOS 26 and at least one language pack installed (as of `AppleSpeech.refresh()`). A dictation in a
    /// language whose pack is missing has macOS fetch it first.
    public nonisolated var isOnDisk: Bool { AppleSpeech.canRun && AppleSpeech.hasInstalledLanguage }

    /// Installs the pack for the Mac's language if needed and prepares the model.
    public func load(progress: LoadProgress?) async throws {
        if warm != nil { return }
        guard #available(macOS 26, *) else { throw SpeechEngineError.loadFailed("Apple Speech needs macOS 26.") }
        let locale = try await AppleSpeech.locale(for: nil)
        try await AppleSpeech.ensureInstalled(locale, progress: progress)
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        let analyzer = SpeechAnalyzer(modules: [transcriber], options: Self.options)
        do {
            let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
            try await analyzer.prepareToAnalyze(in: format)
        } catch {
            throw SpeechEngineError.loadFailed(error.localizedDescription)
        }
        await analyzer.cancelAndFinishNow()
        warm = locale.language.languageCode?.identifier
    }

    public func transcribe(samples: [Float], language: String?) async throws -> Transcript {
        guard #available(macOS 26, *) else { throw SpeechEngineError.loadFailed("Apple Speech needs macOS 26.") }
        guard samples.count >= Int(speechSampleRate) / 4 else { throw SpeechEngineError.tooShort }
        if let language, !model.languages.supports(language) { throw SpeechEngineError.unsupportedLanguage(language) }
        let locale = try await AppleSpeech.locale(for: language)
        try await AppleSpeech.ensureInstalled(locale, progress: nil)
        let code = locale.language.languageCode?.identifier ?? AppleSpeech.languageCode(language)

        let start = Date()
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        let analyzer = SpeechAnalyzer(modules: [transcriber], options: Self.options)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw SpeechEngineError.loadFailed("Apple Speech found no audio format.")
        }
        let buffer = try AppleSpeech.buffer(samples, in: format)
        let (stream, input) = AsyncStream.makeStream(of: AnalyzerInput.self)
        let reader = Task {
            var parts: [String] = []
            for try await result in transcriber.results where result.isFinal {
                parts.append(String(result.text.characters))
            }
            return parts
        }
        do {
            try await analyzer.start(inputSequence: stream)
            input.yield(AnalyzerInput(buffer: buffer))
            input.finish()
            try await analyzer.finalizeAndFinishThroughEndOfInput()
        } catch {
            input.finish()
            reader.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }
        let parts = try await reader.value
        warm = code
        return Transcript(text: AppleSpeech.join(parts, language: code), language: code,
                          audioSeconds: Double(samples.count) / speechSampleRate,
                          processingSeconds: Date().timeIntervalSince(start))
    }

    public func unload() async {
        guard warm != nil else { return }
        warm = nil
        if #available(macOS 26, *) { await SpeechModels.endRetention() }
    }

    @available(macOS 26, *)
    private static var options: SpeechAnalyzer.Options {
        SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .processLifetime)
    }
}
