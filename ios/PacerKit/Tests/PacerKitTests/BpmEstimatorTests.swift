import Foundation
import Testing
@testable import PacerKit

@Suite("BpmEstimator")
struct BpmEstimatorTests {
    /// Minimal reader for the bundled 16-bit mono loops (true BPM known,
    /// because Pacer synthesized them).
    private func loop(_ bpm: Int) throws -> ([Float], Double) {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Pacer/Resources/Audio/demo-\(bpm).wav")
        let data = [UInt8](try Data(contentsOf: url))
        let rate = Double(UInt32(data[24]) | UInt32(data[25]) << 8 | UInt32(data[26]) << 16)
        let samples = stride(from: 44, to: data.count - 1, by: 2).map {
            Float(Int16(bitPattern: UInt16(data[$0]) | UInt16(data[$0 + 1]) << 8)) / 32768
        }
        return (samples, rate)
    }

    /// Error in percent against the nearest usable octave.
    private func error(_ estimate: Double, _ truth: Double) -> Double {
        [0.5, 1, 2].map { abs(estimate * $0 / truth - 1) * 100 }.min()!
    }

    @Test("recovers the tempo of every bundled loop within 1%", arguments: [82, 120, 140, 150, 160, 170, 180])
    func bundledLoops(bpm: Int) throws {
        let (samples, rate) = try loop(bpm)
        let estimate = try #require(BpmEstimator.estimate(samples: samples, sampleRate: rate))
        #expect(error(estimate.bpm, Double(bpm)) < 1, "estimated \(estimate.bpm)")
        #expect(estimate.confidence > 0.15)
    }

    @Test("survives loud noise, human timing and an off-beat pattern", arguments: [93.0, 127.5, 174.0])
    func messyAudio(bpm: Double) throws {
        let rate = 22050.0
        let rng = Mulberry32(seed: UInt32(bpm))
        var x = (0..<Int(rate * 30)).map { _ in Float(rng.next() * 2 - 1) * 0.08 }
        let beat = 60 / bpm
        for i in 0..<Int(30 / beat) - 1 {
            for (offset, level) in [(0.0, Float(0.8)), (0.5, 0.3)] {
                let time = (Double(i) + offset) * beat + (rng.next() - 0.5) * 0.02
                let start = max(0, Int(time * rate))
                for n in 0..<1800 where start + n < x.count {
                    let s = Double(n) / rate
                    x[start + n] += level * Float(exp(-s * 40) * sin(2 * .pi * 90 * s))
                }
            }
        }
        let estimate = try #require(BpmEstimator.estimate(samples: x, sampleRate: rate))
        #expect(error(estimate.bpm, bpm) < 1.5, "estimated \(estimate.bpm)")
    }

    @Test("is unsure about audio without a beat and refuses clips that are too short")
    func noBeat() {
        let rng = Mulberry32(seed: 5)
        let hiss = (0..<22050 * 20).map { _ in Float(rng.next() * 2 - 1) * 0.3 }
        #expect((BpmEstimator.estimate(samples: hiss, sampleRate: 22050)?.confidence ?? 0) < 0.15)
        #expect(BpmEstimator.estimate(samples: [Float](repeating: 0, count: 22050 * 20), sampleRate: 22050) == nil)
        #expect(BpmEstimator.estimate(samples: Array(hiss.prefix(22050)), sampleRate: 22050) == nil)
    }
}
