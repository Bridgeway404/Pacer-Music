import AVFoundation
import XCTest
@testable import Pacer

final class AudioEngineTests: XCTestCase {
    /// The first thing every new user does: play a bundled demo loop.
    func testBundledDemoLoopPlays() throws {
        let engine = DemoTempoEngine()
        try engine.load(resourceName: "demo-160", sourceBpm: 160)
        try engine.play()
        XCTAssertEqual(engine.status.state, .playing)
        engine.stop()
    }
}
