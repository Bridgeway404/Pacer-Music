import Foundation
import Testing
@testable import PacerKit

@Suite("StreamingPlayerMonitor")
struct StreamingPlayerMonitorTests {
    private func playing() -> StreamingPlayerMonitor {
        var m = StreamingPlayerMonitor()
        m.beginLoading()
        m.commanded(playing: true, at: at(0))
        return m
    }

    @Test("A slow load is neither a pause nor the end of the queue")
    func slowLoad() {
        var m = StreamingPlayerMonitor()
        m.beginLoading()
        for s in 1...20 {
            #expect(m.observe(s < 10 ? .paused : .stopped, position: 0, at: at(Double(s))) == nil)
        }
        m.commanded(playing: true, at: at(20))
        #expect(m.observe(.paused, position: 0, at: at(21)) == nil, "still settling")
        for s in 23...30 { #expect(m.observe(.playing, position: 5, at: at(Double(s))) == nil) }
    }

    @Test("Pause and play from the headphones are noticed once each")
    func external() {
        var m = playing()
        #expect(m.observe(.paused, position: 40, at: at(5)) == nil, "one poll is not proof")
        #expect(m.observe(.paused, position: 40, at: at(6)) == .pausedExternally)
        #expect(m.observe(.paused, position: 40, at: at(7)) == nil)
        _ = m.observe(.playing, position: 40, at: at(8))
        #expect(m.observe(.playing, position: 41, at: at(9)) == .resumedExternally)
        #expect(m.observe(.playing, position: 42, at: at(10)) == nil)
    }

    @Test("The end of the queue is an end, whether shown as stopped or paused at zero",
          arguments: [StreamingPlayerMonitor.Status.stopped, .paused])
    func end(status: StreamingPlayerMonitor.Status) {
        var m = playing()
        _ = m.observe(status, position: 0, at: at(5))
        #expect(m.observe(status, position: 0, at: at(6)) == .ended)
        #expect(m.observe(status, position: 0, at: at(7)) == nil)
    }

    @Test("A pause Pacer ordered raises nothing")
    func ownPause() {
        var m = playing()
        m.commanded(playing: false, at: at(10))
        for s in 13...16 { #expect(m.observe(.paused, position: 0, at: at(Double(s))) == nil) }
    }
}
