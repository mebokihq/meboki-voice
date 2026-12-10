import AVFoundation
import MebokiVoiceCore

/// Reads any audio file AVFoundation can open into 16 kHz mono Float32.
public enum AudioFileReader {
    public enum ReadError: Error { case noFormat, convertFailed(String) }

    public static func samples(of url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        guard let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: speechSampleRate,
                                         channels: 1, interleaved: false),
              let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                           frameCapacity: AVAudioFrameCount(file.length))
        else { throw ReadError.noFormat }
        try file.read(into: input)
        return try convert(input, to: target)
    }

    /// Converts a buffer in any format to 16 kHz mono Float32 samples.
    public static func convert(_ input: AVAudioPCMBuffer, to target: AVAudioFormat) throws -> [Float] {
        if input.format == target, let data = input.floatChannelData {
            return Array(UnsafeBufferPointer(start: data[0], count: Int(input.frameLength)))
        }
        guard let converter = AVAudioConverter(from: input.format, to: target) else { throw ReadError.noFormat }
        let ratio = target.sampleRate / input.format.sampleRate
        let capacity = AVAudioFrameCount(Double(input.frameLength) * ratio + 1024)
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { throw ReadError.noFormat }
        var fed = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            if fed { outStatus.pointee = .endOfStream; return nil }
            fed = true
            outStatus.pointee = .haveData
            return input
        }
        if status == .error { throw ReadError.convertFailed(error?.localizedDescription ?? "unknown") }
        guard let data = output.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(output.frameLength)))
    }
}
