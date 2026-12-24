import Foundation
import Testing
@testable import PacerKit

/// Runs the engine the way a phone does: samples at the sensor's pace plus a
/// 1 Hz tick. The original engine passed every 0.6 s test and never locked at
/// real pedometer rates (> 2.5 s), so rate is a first-class test dimension.
private struct Rig {
    let engine = CadenceEngine()
    var t = 0.0
    var decisions: [CadenceDecision] = []
    var nextTick = 1.0
    let rng = Mulberry32(seed: 11)

    mutating func run(seconds: Double, interval: Double, jitter: Double = 0, noise: Double = 0,
                      spm: (Double) -> Double) {
        let start = t, end = t + seconds
        while true {
            let next = t + interval + (rng.next() * 2 - 1) * jitter
            guard next <= end else { break }
            tick(until: next)
            t = next
            let value = spm(t - start)
            let noisy = value > 0 ? value + (rng.next() * 2 - 1) * noise : 0
            if let d = engine.addSample(makeSample(t: t, spm: noisy)).decision { decisions.append(d) }
        }
        tick(until: end)
        t = end
    }

    mutating func silence(seconds: Double) {
        tick(until: t + seconds)
        t += seconds
    }

    private mutating func tick(until end: Double) {
        while nextTick < end {
            if let d = engine.tick(now: at(nextTick)).decision { decisions.append(d) }
            nextTick += 1
        }
    }

    func first(_ kind: CadenceDecision.Kind, after s: Double) -> Double? {
        decisions.first { $0.kind == kind && $0.at > at(s) }.map { $0.at.timeIntervalSince(at(s)) }
    }
}

@Suite("Cadence engine at real sensor rates")
struct CadenceSensorRateTests {
    static let intervals = [0.6, 1.0, 2.0, 2.56, 3.0]

    @Test("locks within 10 s at every sensor rate", arguments: intervals)
    func locks(interval: Double) throws {
        var rig = Rig()
        rig.run(seconds: 40, interval: interval, noise: 2) { _ in 160 }
        let lock = try #require(rig.first(.initialLock, after: 0))
        #expect(lock <= 10)
        #expect(rig.decisions.count == 1) // no false stop, no thrash
    }

    @Test("follows +10 and −10 SPM within 15 s at every sensor rate", arguments: intervals)
    func followsSteps(interval: Double) throws {
        for delta in [10.0, -10.0] {
            var rig = Rig()
            rig.run(seconds: 60, interval: interval, noise: 1.5) { _ in 165 }
            rig.run(seconds: 60, interval: interval, noise: 1.5) { _ in 165 + delta }
            let latency = try #require(rig.first(.retarget, after: 60))
            #expect(latency >= 4 && latency <= 15)
            #expect(abs(Double(rig.engine.currentTarget!) - (165 + delta)) <= 3)
        }
    }

    @Test("irregular delivery does not look like stopping")
    func irregularDelivery() {
        var rig = Rig()
        rig.run(seconds: 300, interval: 3, jitter: 2, noise: 3) { _ in 168 }
        #expect(!rig.decisions.contains { $0.kind == .stop })
        #expect(rig.decisions.count <= 4)
    }

    @Test("holds steady for 10 minutes of ±4 SPM noise without distracting changes")
    func longSteadyRun() {
        var rig = Rig()
        rig.run(seconds: 600, interval: 2.56, jitter: 0.4, noise: 4) { _ in 170 }
        #expect(rig.decisions.filter { $0.kind == .retarget }.count <= 6)
        #expect(abs(rig.engine.currentTarget! - 170) <= 4)
    }

    @Test("ignores a one-reading anomaly at pedometer rate", arguments: [90.0, 230.0])
    func singleAnomaly(value: Double) {
        var rig = Rig()
        rig.run(seconds: 60, interval: 2.56) { _ in 165 }
        rig.run(seconds: 3, interval: 2.56) { _ in value }
        rig.run(seconds: 60, interval: 2.56) { _ in 165 }
        #expect(rig.decisions.map(\.kind) == [.initialLock])
    }

    @Test("walk → run → walk is followed in both directions")
    func walkRunWalk() throws {
        var rig = Rig()
        rig.run(seconds: 60, interval: 2.56, noise: 2) { _ in 112 }
        #expect(abs(rig.engine.currentTarget! - 112) <= 3)
        rig.run(seconds: 60, interval: 2.56, noise: 2) { _ in 166 }
        #expect(try #require(rig.first(.retarget, after: 60)) <= 15)
        #expect(abs(rig.engine.currentTarget! - 166) <= 3)
        rig.run(seconds: 60, interval: 2.56, noise: 2) { _ in 112 }
        #expect(abs(rig.engine.currentTarget! - 112) <= 3)
    }

    @Test("traffic light: silence stops, new steps resume and re-lock")
    func stopAndResume() throws {
        var rig = Rig()
        rig.run(seconds: 60, interval: 2.56) { _ in 165 }
        rig.silence(seconds: 30)
        #expect(try #require(rig.first(.stop, after: 60)) <= 9)
        rig.run(seconds: 30, interval: 2.56) { _ in 172 }
        #expect(rig.decisions.map(\.kind) == [.initialLock, .stop, .resume, .initialLock])
        #expect(rig.engine.currentTarget == 172)
    }

    @Test("a zero reading followed by silence stops sooner than plain silence")
    func zeroThenSilence() throws {
        var rig = Rig()
        rig.run(seconds: 60, interval: 2.56) { _ in 165 }
        rig.run(seconds: 2.6, interval: 2.56) { _ in 0 }
        rig.silence(seconds: 10)
        #expect(try #require(rig.first(.stop, after: 60)) <= 7)
    }

    @Test("a persistent 3 SPM offset is trimmed, slowly")
    func fineTrim() throws {
        var rig = Rig()
        rig.run(seconds: 60, interval: 2.56) { _ in 165 }
        rig.run(seconds: 60, interval: 2.56) { _ in 168 }
        #expect(try #require(rig.first(.retarget, after: 60)) >= 12)
        #expect(rig.engine.currentTarget == 168)
    }

    @Test("duplicate and out-of-order samples are ignored")
    func outOfOrder() {
        let engine = CadenceEngine()
        feed(engine, constantSeries(160, 10))
        for _ in 0..<20 { engine.addSample(makeSample(t: 1, spm: 220)) }
        #expect(engine.currentSmoothed == 160)
    }
}

@Suite("PedometerCadence")
struct PedometerCadenceTests {
    @Test("uses the system's instantaneous cadence when present")
    func instantaneous() {
        var p = PedometerCadence()
        #expect(p.spm(cumulativeSteps: 20, start: at(0), end: at(8), stepsPerSecond: 2.75) == 165)
    }

    @Test("reports zero after a stop, not the run's average")
    func stopIsNotAverage() {
        var p = PedometerCadence()
        _ = p.spm(cumulativeSteps: 2750, start: at(0), end: at(1000), stepsPerSecond: 2.75)
        // Standing still: steps frozen, no instantaneous cadence. The old
        // fallback (2750 / 1003 s) would have claimed 164 SPM here.
        #expect(p.spm(cumulativeSteps: 2750, start: at(0), end: at(1003), stepsPerSecond: nil) == 0)
        #expect(p.spm(cumulativeSteps: 2750, start: at(0), end: at(1006), stepsPerSecond: 0) == 0)
    }

    @Test("derives cadence from the steps since the previous report")
    func delta() {
        var p = PedometerCadence()
        _ = p.spm(cumulativeSteps: 100, start: at(0), end: at(60), stepsPerSecond: nil)
        #expect(p.spm(cumulativeSteps: 107, start: at(0), end: at(62.5), stepsPerSecond: nil) == 168)
        #expect(p.spm(cumulativeSteps: 108, start: at(0), end: at(62.7), stepsPerSecond: nil) == nil)
    }

    @Test("Silence while nobody was listening is not a stop")
    func pausedRunOrSuspendedApp() {
        let engine = CadenceEngine()
        for i in 0...10 { engine.addSample(CadenceSample(capturedAt: at(Double(i) * 3), spm: 160, source: .coreMotion)) }
        #expect(engine.currentState == .locked)
        engine.ignoreSilence(until: at(90))
        #expect(engine.tick(now: at(91)).decision == nil)
        #expect(engine.addSample(CadenceSample(capturedAt: at(93), spm: 161, source: .coreMotion)).state == .locked)
        #expect(engine.tick(now: at(120)).decision?.kind == .stop, "real silence afterwards still counts")
    }
}
