import Foundation
import Testing
@testable import PacerKit

@Suite("Adaptation and rate measurement")
struct AdaptationMeterTests {
    @Test("Latency runs from the first departing reading to matching music")
    func latency() {
        var meter = AdaptationMeter()
        meter.reading(150, at: at(0))
        meter.retargeted(to: 150, at: at(6), byRunner: true)
        #expect(meter.music(spm: 150, at: at(7)) == .init(targetSpm: 150, total: 7, sinceDecision: 1))
        meter.reading(151, at: at(20))
        meter.reading(165, at: at(23))
        meter.reading(166, at: at(26))
        meter.retargeted(to: 165, at: at(32), byRunner: true)
        #expect(meter.music(spm: 158, at: at(33)) == nil)
        #expect(meter.music(spm: 163, at: at(35)) == .init(targetSpm: 165, total: 12, sinceDecision: 3))
        #expect(meter.music(spm: 165, at: at(36)) == nil, "reported once")
    }

    @Test("A wobble does not start the clock early")
    func wobble() {
        var meter = AdaptationMeter()
        meter.retargeted(to: 160, at: at(0), byRunner: true)
        _ = meter.music(spm: 160, at: at(0))
        meter.reading(170, at: at(5))
        meter.reading(161, at: at(8))
        meter.reading(170, at: at(50))
        meter.retargeted(to: 170, at: at(56), byRunner: true)
        #expect(meter.music(spm: 170, at: at(58))?.total == 8)
    }

    @Test("Pace Me is timed from the tap; a stop cancels")
    func paceAndCancel() {
        var meter = AdaptationMeter()
        meter.reading(150, at: at(0))
        meter.retargeted(to: 170, at: at(10), byRunner: false)
        #expect(meter.music(spm: 170, at: at(13))?.total == 3)
        meter.retargeted(to: 180, at: at(20), byRunner: false)
        meter.cancel()
        #expect(meter.music(spm: 180, at: at(21)) == nil)
    }

    @Test("Measured rate exposes a player that ignores the request")
    func measuredRate() {
        var meter = RateMeter()
        for s in 0...3 { meter.add(position: Double(s), at: at(Double(s))) }
        #expect(meter.rate == nil, "too short to tell")
        for s in 4...12 { meter.add(position: Double(s) * 1.1, at: at(Double(s))) }
        for s in 13...24 { meter.add(position: Double(s) * 1.1, at: at(Double(s))) }
        #expect(abs((meter.rate ?? 0) - 1.1) < 0.001)
        meter.add(position: 0, at: at(25)) // next song
        #expect(meter.rate == nil)
    }
}
