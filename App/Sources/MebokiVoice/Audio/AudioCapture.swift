import AudioToolbox
import AVFoundation
import MebokiVoiceCore

/// Records the chosen input device (Settings › Microphone; the system default unless one is picked) as 16 kHz mono Float32 while a dictation runs (PLAN §6.2). The engine is
/// made at `start` and torn down at `stop`, so an idle app never holds the microphone (no orange dot, no
/// AirPods headset switch while not dictating).
final class AudioCapture {
    enum CaptureError: LocalizedError {
        case noInput
        case converter

        var errorDescription: String? {
            switch self {
            case .noInput: return "No microphone is available."
            case .converter: return "The microphone's audio format isn't supported."
            }
        }
    }

    /// Level of the last ~20 ms block (RMS), on the main queue.
    var onLevel: ((Float) -> Void)?
    /// The first samples arrived (the mic is live), on the main queue.
    var onFirstSamples: (() -> Void)?

    private var engine: AVAudioEngine?
    private let lock = NSLock()
    private var samples: [Float] = []
    private var gotFirst = false
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: speechSampleRate,
                                       channels: 1, interleaved: false)!

    var isRunning: Bool { engine?.isRunning == true }
    /// Seconds of audio per `onLevel` call (one tap block at the device's rate).
    private(set) var blockSeconds: TimeInterval = 1024 / 48_000

    /// - Parameter device: the input to record from; nil for the system default.
    func start(device: AudioDeviceID? = nil) throws {
        _ = stop()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        if var id = device, let unit = input.audioUnit {
            // Before the format is read: the device decides it.
            let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                              &id, UInt32(MemoryLayout<AudioDeviceID>.size))
            if status != noErr { Log.write("record: couldn't pick input device \(id) (\(status)); using the default") }
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw CaptureError.noInput }
        guard let converter = AVAudioConverter(from: format, to: target) else { throw CaptureError.converter }
        lock.lock(); samples = []; samples.reserveCapacity(Int(speechSampleRate) * 30); gotFirst = false; lock.unlock()

        blockSeconds = 1024 / format.sampleRate
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            self?.append(buffer, converter: converter)
        }
        engine.prepare()
        try engine.start()
        self.engine = engine
    }

    /// The newest `seconds` of the recording so far (for the island's live text) and the recording's length.
    func tail(seconds: Double) -> (samples: [Float], recordedSeconds: Double) {
        lock.lock(); defer { lock.unlock() }
        let n = min(samples.count, Int(seconds * speechSampleRate))
        return (Array(samples.suffix(n)), Double(samples.count) / speechSampleRate)
    }

    /// Stops recording and returns everything recorded since `start`.
    func stop() -> [Float] {
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        lock.lock(); defer { lock.unlock() }
        let out = samples
        samples = []
        return out
    }

    private func append(_ buffer: AVAudioPCMBuffer, converter: AVAudioConverter) {
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 64)
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let data = out.floatChannelData, out.frameLength > 0 else { return }
        let chunk = UnsafeBufferPointer(start: data[0], count: Int(out.frameLength))
        let level = AudioLevel.rms(chunk)
        lock.lock()
        samples.append(contentsOf: chunk)
        let first = !gotFirst
        gotFirst = true
        lock.unlock()
        DispatchQueue.main.async { [weak self] in
            if first { self?.onFirstSamples?() }
            self?.onLevel?(level)
        }
    }

    static var permission: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .audio) }

    static func requestPermission() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }
}
