import Foundation

/// Offline tempo estimation for audio the runner owns.
///
/// Onset-energy envelope → autocorrelation → harmonic comb scoring. Runs
/// on-device; no service, no upload. Octave errors (85 vs 170) are common in
/// any tempo detector and harmless here, because matching already considers
/// ½× and 2×. The runner can always correct the value by ear.
public enum BpmEstimator {
    public struct Estimate: Sendable, Equatable {
        public let bpm: Double
        /// 0–1: how periodic the onsets are. Below ~0.15 treat as a guess.
        public let confidence: Double
    }

    public static func estimate(
        samples: [Float], sampleRate: Double, range: ClosedRange<Double> = 70...190
    ) -> Estimate? {
        let hopRate = 200.0 // envelope frames per second
        let hop = Int(sampleRate / hopRate)
        guard hop > 0, samples.count > hop * Int(hopRate) * 6 else { return nil } // ≥ 6 s
        let frameRate = sampleRate / Double(hop)
        let onsets = onsetEnvelope(samples, sampleRate: sampleRate, hop: hop)

        // Autocorrelation out to four beats of the slowest tempo.
        let maxLag = min(onsets.count / 2, Int(4 * 60 / range.lowerBound * frameRate) + 2)
        guard maxLag > 8 else { return nil }
        var ac = [Double](repeating: 0, count: maxLag + 1)
        onsets.withUnsafeBufferPointer { o in
            for lag in 0...maxLag {
                var sum = 0.0
                for i in 0..<(o.count - lag) { sum += o[i] * o[i + lag] }
                ac[lag] = sum / Double(o.count - lag)
            }
        }
        guard ac[0] > 0 else { return nil }
        func value(_ lag: Double) -> Double {
            let i = Int(lag)
            guard i + 1 <= maxLag else { return 0 }
            let f = lag - Double(i)
            return (ac[i] * (1 - f) + ac[i + 1] * f) / ac[0]
        }

        var best = (bpm: 0.0, score: -Double.infinity)
        var bpm = range.lowerBound
        while bpm <= range.upperBound {
            let beat = 60 / bpm * frameRate
            let comb = (value(beat) + value(2 * beat) + value(3 * beat) + value(4 * beat)) / 4
            // Only a tie-breaker between octaves, which are equivalent for a
            // runner. Anything stronger turns fast songs into 2/3-tempo ones.
            let octaves = log2(bpm / 130)
            let score = comb * (1 - 0.03 * abs(octaves))
            if score > best.score { best = (bpm, score) }
            bpm += 0.25
        }
        guard best.score > 0 else { return nil }

        // Refine on the 4-beat lag, where a given BPM error is 4× more visible.
        let coarse = 4 * 60 / best.bpm * frameRate
        let around = max(1, Int(coarse) - 4)...min(maxLag - 1, Int(coarse) + 5)
        var refined = best.bpm
        if let peak = around.max(by: { ac[$0] < ac[$1] }), peak > around.lowerBound, peak < around.upperBound {
            let (a, b, c) = (ac[peak - 1], ac[peak], ac[peak + 1])
            let curvature = a - 2 * b + c
            let offset = curvature < 0 ? 0.5 * (a - c) / curvature : 0
            refined = 4 * 60 * frameRate / (Double(peak) + offset)
        }
        let beat = 60 / best.bpm * frameRate
        return Estimate(bpm: refined, confidence: min(1, max(0, (value(beat) + value(2 * beat)) / 2)))
    }

    /// Positive changes of log energy in low / mid / high bands, mean removed.
    private static func onsetEnvelope(_ samples: [Float], sampleRate: Double, hop: Int) -> [Double] {
        let lowAlpha = Float(1 - exp(-2 * Double.pi * 180 / sampleRate))
        let midAlpha = Float(1 - exp(-2 * Double.pi * 2500 / sampleRate))
        var low: Float = 0, mid: Float = 0
        let frames = samples.count / hop
        var previous = (0.0, 0.0, 0.0)
        var envelope = [Double](repeating: 0, count: frames)
        samples.withUnsafeBufferPointer { x in
            for frame in 0..<frames {
                var e: (Float, Float, Float) = (0, 0, 0)
                for i in (frame * hop)..<((frame + 1) * hop) {
                    low += lowAlpha * (x[i] - low)
                    mid += midAlpha * (x[i] - mid)
                    let band = mid - low, high = x[i] - mid
                    e.0 += low * low
                    e.1 += band * band
                    e.2 += high * high
                }
                let scale = 1000 / Double(hop)
                let now = (
                    log(1 + Double(e.0) * scale), log(1 + Double(e.1) * scale), log(1 + Double(e.2) * scale)
                )
                if frame > 0 {
                    envelope[frame] = max(0, now.0 - previous.0) + max(0, now.1 - previous.1)
                        + max(0, now.2 - previous.2)
                }
                previous = now
            }
        }
        // Light smoothing tolerates human timing and lag quantization.
        var smooth = envelope
        for i in 2..<max(2, frames - 2) {
            smooth[i] = (envelope[i - 2] + 2 * envelope[i - 1] + 3 * envelope[i]
                + 2 * envelope[i + 1] + envelope[i + 2]) / 9
        }
        let mean = smooth.reduce(0, +) / Double(max(1, frames))
        return smooth.map { $0 - mean }
    }
}
