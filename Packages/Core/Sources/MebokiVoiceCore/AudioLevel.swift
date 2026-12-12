import Foundation

/// Plain level math on 16 kHz mono samples: the island's wave, "didn't hear anything", the benchmark.
public enum AudioLevel {
    /// Root mean square of `samples` (0 for none).
    public static func rms<C: Collection>(_ samples: C) -> Float where C.Element == Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for s in samples { sum += s * s }
        return (sum / Float(samples.count)).squareRoot()
    }

    /// dBFS of an RMS value, floored at -100.
    public static func decibels(_ rms: Float) -> Float {
        rms <= 0.00001 ? -100 : 20 * log10(rms)
    }

    /// RMS per frame (`frameLength` samples; 320 = 20 ms at 16 kHz).
    public static func frameLevels(_ samples: [Float], frameLength: Int = 320) -> [Float] {
        guard frameLength > 0, !samples.isEmpty else { return [] }
        return stride(from: 0, to: samples.count, by: frameLength).map { start in
            rms(samples[start..<min(start + frameLength, samples.count)])
        }
    }

    /// True when no 20 ms frame rises above `thresholdDB` (default -60 dBFS): nothing worth transcribing.
    /// A coarse gate before the engine. It was -45 until stage 6, which dropped quiet speech (a FLEURS clip peaks
    /// at -45.7); noise that passes is `HallucinationFilter`'s job.
    public static func isNearSilent(_ samples: [Float], thresholdDB: Float = -60) -> Bool {
        !frameLevels(samples).contains { decibels($0) > thresholdDB }
    }
}
