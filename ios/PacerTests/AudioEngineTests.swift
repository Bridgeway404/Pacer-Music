import AVFoundation
import PacerKit
import XCTest
@testable import Pacer

/// Renders the real engine graph offline and measures what comes out.
@MainActor
final class AudioRenderingTests: XCTestCase {
    private let output = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!

    private func offlineEngine() throws -> AdaptiveAudioEngine {
        let audio = AdaptiveAudioEngine(managesSession: false)
        try audio.engine.enableManualRenderingMode(.offline, format: output, maximumFrameCount: 4096)
        return audio
    }

    private func render(_ audio: AdaptiveAudioEngine, seconds: Double) throws -> [Float] {
        let buffer = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: 4096)!
        var out: [Float] = []
        while out.count < Int(seconds * 44_100) {
            let status = try audio.engine.renderOffline(4096, to: buffer)
            XCTAssertEqual(status, .success)
            out.append(contentsOf: UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        }
        return out
    }

    private func loop(_ bpm: Int) throws -> AdaptiveAudioEngine.Source {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "demo-\(bpm)", withExtension: "wav"))
        return .init(url: url, loops: true)
    }

    private func sineFile(hz: Double, seconds: Double, channels: AVAudioChannelCount = 2) throws -> URL {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: channels)!
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).caf")
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let frames = AVAudioFrameCount(seconds * 44_100)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for c in 0..<Int(channels) {
            for i in 0..<Int(frames) {
                buffer.floatChannelData![c][i] = Float(0.5 * sin(2 * .pi * hz * Double(i) / 44_100))
            }
        }
        try file.write(from: buffer)
        return url
    }

    private func level(_ x: some Collection<Float>) -> Float {
        sqrt(x.reduce(0) { $0 + $1 * $1 } / Float(max(1, x.count)))
    }

    private func wait(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// The core promise, measured: a 160 BPM recording leaves the engine at
    /// the runner's tempo.
    func testOutputTempoMatchesRequestedTempo() throws {
        for (bpm, target) in [(160, 176.0), (160, 144.0), (82, 85.0), (180, 172.0)] {
            let audio = try offlineEngine()
            try audio.play(loop(bpm), rate: target / Double(bpm))
            let samples = try render(audio, seconds: 24)
            let estimate = try XCTUnwrap(BpmEstimator.estimate(samples: samples, sampleRate: 44_100))
            let error = [0.5, 1, 2].map { abs(estimate.bpm * $0 / target - 1) }.min()!
            print("PROBE tempo source=\(bpm) requested=\(target) measured=\(estimate.bpm)")
            XCTAssertLessThan(error, 0.01)
            audio.stop()
        }
    }

    func testPitchIsPreserved() throws {
        for rate in [0.80, 0.9, 1.1, 1.25] {
            let audio = try offlineEngine()
            try audio.play(.init(url: sineFile(hz: 440, seconds: 12)), rate: rate)
            let x = try render(audio, seconds: 5)[44_100...(4 * 44_100)]
            var crossings = 0
            for i in (x.startIndex + 1)..<x.endIndex where x[i - 1] < 0 && x[i] >= 0 { crossings += 1 }
            let hz = Double(crossings) / 3
            print("PROBE pitch rate=\(rate) measured=\(hz) Hz (unshifted would be \(440 * rate))")
            XCTAssertEqual(hz, 440, accuracy: 6)
            audio.stop()
        }
    }

    /// Mono 22 kHz → stereo 44.1 kHz → mono again: mismatched formats are
    /// exactly what used to be able to bring the player down.
    func testSwitchingBetweenFormatsKeepsPlaying() throws {
        let audio = try offlineEngine()
        try audio.play(loop(160), rate: 1)
        XCTAssertGreaterThan(level(try render(audio, seconds: 1)), 0.01)
        try audio.play(.init(url: sineFile(hz: 330, seconds: 20)), rate: 1.05, fade: 0.5)
        wait(0.8)
        XCTAssertGreaterThan(level(try render(audio, seconds: 1)), 0.05)
        try audio.play(.init(url: sineFile(hz: 330, seconds: 20, channels: 1)), rate: 1, fade: 0)
        XCTAssertGreaterThan(level(try render(audio, seconds: 1)), 0.05)
        audio.stop()
    }

    func testRampPassesThroughIntermediateTempos() throws {
        let audio = try offlineEngine()
        try audio.play(loop(160), rate: 1)
        audio.setRate(1.1, ramp: 0.6)
        var seen: [Double] = []
        for _ in 0..<10 {
            wait(0.08)
            seen.append(audio.currentRate)
        }
        XCTAssertEqual(seen, seen.sorted())
        XCTAssertGreaterThan(Set(seen).count, 4)
        XCTAssertEqual(try XCTUnwrap(seen.last), 1.1, accuracy: 0.0001)
        audio.stop()
    }

    func testTrackEndIsAnnouncedInTimeToCrossfade() throws {
        let audio = try offlineEngine()
        var endings = 0
        audio.onEvent = { if case .trackEnding = $0 { endings += 1 } }
        try audio.play(.init(url: sineFile(hz: 440, seconds: 8)), rate: 1)
        _ = try render(audio, seconds: 2)
        wait(0.7)
        XCTAssertEqual(endings, 0)
        _ = try render(audio, seconds: 3)
        wait(1.2)
        XCTAssertEqual(endings, 1)
        audio.stop()
    }

    func testDuckingLowersAndRestoresVolume() throws {
        let audio = try offlineEngine()
        try audio.play(.init(url: sineFile(hz: 440, seconds: 60)), rate: 1)
        let full = level(try render(audio, seconds: 1))
        audio.setDucked(true)
        wait(1.8)
        XCTAssertLessThan(level(try render(audio, seconds: 1).suffix(22_050)), full * 0.4)
        audio.setDucked(false)
        wait(0.9)
        XCTAssertEqual(level(try render(audio, seconds: 1).suffix(22_050)), full, accuracy: full * 0.1)
        audio.stop()
    }

    func testRejectsFilesWithoutAudio() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("not-audio.mp3")
        try Data("hello".utf8).write(to: url)
        XCTAssertThrowsError(try offlineEngine().play(.init(url: url), rate: 1))
    }
}

/// The live engine on the Simulator's audio output, with system events injected.
@MainActor
final class AudioInterruptionTests: XCTestCase {
    private var audio: AdaptiveAudioEngine!
    private var events: [String] = []

    override func setUp() async throws {
        audio = AdaptiveAudioEngine()
        events = []
        audio.onEvent = { [unowned self] in self.events.append("\($0)") }
        let url = try XCTUnwrap(Bundle.main.url(forResource: "demo-160", withExtension: "wav"))
        try audio.play(.init(url: url, loops: true), rate: 1.05)
        XCTAssertTrue(audio.engine.isRunning)
    }

    override func tearDown() async throws { audio.stop() }

    private func interruption(_ type: AVAudioSession.InterruptionType, resume: Bool = false) -> Notification {
        var info: [AnyHashable: Any] = [AVAudioSessionInterruptionTypeKey: type.rawValue]
        if resume { info[AVAudioSessionInterruptionOptionKey] = AVAudioSession.InterruptionOptions.shouldResume.rawValue }
        return Notification(name: AVAudioSession.interruptionNotification, userInfo: info)
    }

    func testPhoneCallStopsAndResumeRestoresPositionAndTempo() throws {
        RunLoop.main.run(until: Date().addingTimeInterval(1.6))
        let before = audio.position
        XCTAssertGreaterThan(before, 0.5)
        audio.handleInterruption(interruption(.began))
        XCTAssertFalse(audio.isPlaying)
        audio.handleInterruption(interruption(.ended, resume: true))
        XCTAssertEqual(events, ["interrupted", "interruptionEnded(shouldResume: true)"])
        try audio.resume()
        XCTAssertTrue(audio.isPlaying && audio.engine.isRunning)
        XCTAssertGreaterThanOrEqual(audio.position, before)
        XCTAssertEqual(audio.currentRate, 1.05, accuracy: 0.001)
    }

    func testHeadphonesUnpluggedPauses() throws {
        audio.handleRouteChange(Notification(
            name: AVAudioSession.routeChangeNotification,
            userInfo: [AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue]
        ))
        XCTAssertFalse(audio.isPlaying)
        XCTAssertEqual(events, ["outputLost"])
        try audio.resume()
        XCTAssertTrue(audio.engine.isRunning)
    }

    func testNewOutputDeviceKeepsMusicGoing() {
        audio.engine.stop() // what iOS does before posting the configuration change
        audio.handleConfigurationChange()
        XCTAssertTrue(audio.isPlaying && audio.engine.isRunning)
        XCTAssertTrue(events.isEmpty)
    }

    func testPauseAndResume() throws {
        audio.pause()
        XCTAssertFalse(audio.engine.isRunning)
        try audio.resume()
        XCTAssertTrue(audio.engine.isRunning)
    }
}
