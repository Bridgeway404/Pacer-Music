import PacerKit
import XCTest
@testable import Pacer

/// The whole app loop in real time: simulated runner → cadence engine →
/// director → live audio engine → summary on disk.
@MainActor
final class RunCoordinatorTests: XCTestCase {
    private var defaults: UserDefaults!
    private var coordinator: RunCoordinator!

    override func setUp() async throws {
        let name = "test-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: name)
        coordinator = RunCoordinator(
            defaults: defaults,
            library: LocalMusicLibrary(directory: FileManager.default.temporaryDirectory.appendingPathComponent(name))
        )
        coordinator.providerKind = .simulator
    }

    override func tearDown() async throws { await coordinator.endRun() }

    private func seconds(until timeout: TimeInterval, _ condition: () -> Bool) async throws -> TimeInterval? {
        let start = Date()
        while Date().timeIntervalSince(start) < timeout {
            if condition() { return Date().timeIntervalSince(start) }
            try await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    func testFollowMeAdaptsEndToEnd() async throws {
        coordinator.simulatorProvider.jump(to: 154)
        await coordinator.startRun()
        let started = try await seconds(until: 5) { coordinator.isMusicPlaying && coordinator.currentTrack != nil }
        XCTAssertNotNil(started, "music must start without another tap")

        let settled = try await seconds(until: 15) { abs((coordinator.audibleSpm ?? 0) - 154) <= 4 && coordinator.engineState == .locked }
        XCTAssertNotNil(settled)

        coordinator.simulatorProvider.targetSpm = 170
        let adapted = try await seconds(until: 25) { abs((coordinator.audibleSpm ?? 0) - 170) <= 4 }
        print("PROBE follow-me 154->170 adapted after \(adapted ?? -1) s (runner itself needs 6.4 s)")
        XCTAssertLessThanOrEqual(try XCTUnwrap(adapted), 20)

        // Pace Me takes over, then hands back.
        coordinator.paceTargetSpm = 160
        coordinator.mode = .paceMe
        let paced = try await seconds(until: 10) { abs((coordinator.audibleSpm ?? 0) - 160) <= 1 }
        XCTAssertNotNil(paced)
        coordinator.mode = .followMe
        let back = try await seconds(until: 10) { abs((coordinator.audibleSpm ?? 0) - 170) <= 4 }
        XCTAssertNotNil(back)

        // Steady running: feet and music must agree nearly all of the time,
        // and the song must really play at the rate the engine claims.
        try await Task.sleep(for: .seconds(7))
        var onBeat = 0
        for _ in 0..<50 {
            if abs((coordinator.smoothedSpm ?? 0) - (coordinator.audibleSpm ?? 0)) <= 5 { onBeat += 1 }
            try await Task.sleep(for: .milliseconds(100))
        }
        let measured = try XCTUnwrap(coordinator.measuredRate)
        print("PROBE steady on-beat \(onBeat * 2)%, rate asked \(coordinator.plan?.rate ?? 0) measured \(measured), latency \(coordinator.lastLatency ?? -1) s")
        XCTAssertGreaterThanOrEqual(onBeat, 45)
        XCTAssertEqual(measured, try XCTUnwrap(coordinator.plan?.rate), accuracy: 0.03)
        XCTAssertEqual(coordinator.suspendedTime, 0)

        await coordinator.endRun()
        let summary = try XCTUnwrap(coordinator.lastSummary)
        XCTAssertNotNil(summary.onBeatPercent)
        XCTAssertFalse(summary.songsPlayed.isEmpty)
        let log = try String(contentsOf: XCTUnwrap(coordinator.lastLogURL), encoding: .utf8)
        XCTAssertTrue(log.hasPrefix(RunLog.header))
        XCTAssertTrue(log.contains("adapted to "), "adaptation time must be in the log")
        XCTAssertTrue(LocalSessionStore.logs().contains { $0.lastPathComponent == coordinator.lastLogURL?.lastPathComponent })
        let rows = log.split(separator: "\n")
        XCTAssertGreaterThan(rows.filter { $0.contains(",tick,") }.count, 25)
        print("PROBE log \(rows[rows.count / 2])")
        XCTAssertTrue(LocalSessionStore.loadAll().contains { abs($0.startedAt.timeIntervalSince(summary.startedAt)) < 1 })
    }

    func testStoppingLowersMusicAndResumingContinues() async throws {
        coordinator.simulatorProvider.jump(to: 160)
        await coordinator.startRun()
        _ = try await seconds(until: 10) { coordinator.engineState == .locked }
        coordinator.simulatorProvider.jump(to: 0)
        let stopped = try await seconds(until: 10) { coordinator.syncState == .standing }
        XCTAssertNotNil(stopped)
        XCTAssertTrue(coordinator.isMusicPlaying, "audio must keep running so iOS keeps the app alive")
        coordinator.simulatorProvider.jump(to: 160)
        let again = try await seconds(until: 10) { coordinator.syncState == .matching }
        XCTAssertNotNil(again)
    }

    func testPauseFreezesTheClockAndMusic() async throws {
        coordinator.simulatorProvider.jump(to: 160)
        await coordinator.startRun()
        try await Task.sleep(for: .seconds(2))
        coordinator.togglePause()
        try await Task.sleep(for: .seconds(1.5))
        let frozen = coordinator.elapsed
        XCTAssertFalse(coordinator.isMusicPlaying)
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(coordinator.elapsed, frozen, accuracy: 0.2)
        coordinator.togglePause()
        let playing = try await seconds(until: 3) { coordinator.isMusicPlaying }
        XCTAssertNotNil(playing)
        // The gap in readings must not be taken for a stop.
        let falseStop = try await seconds(until: 3) { coordinator.engineState == .stopped }
        XCTAssertNil(falseStop)
    }

    func testStartRightAfterEndIsSafe() async throws {
        coordinator.simulatorProvider.jump(to: 160)
        await coordinator.startRun()
        try await Task.sleep(for: .seconds(1))
        async let ending: Void = coordinator.endRun()
        async let starting: Void = coordinator.startRun()
        _ = await (ending, starting)
        if !coordinator.isActive { await coordinator.startRun() }
        try await Task.sleep(for: .seconds(2))
        XCTAssertTrue(coordinator.isActive && coordinator.isMusicPlaying)
    }

    func testDiagnosticsCanBeSwitchedOff() async throws {
        coordinator.recordsDiagnostics = false
        await coordinator.startRun()
        await coordinator.endRun()
        XCTAssertNotNil(coordinator.lastSummary)
        XCTAssertNil(coordinator.lastLogURL)
    }

    func testTempoCheckTellsObeyedFromAcceptedFromRefused() {
        func steps(_ values: [(Double, Double, Double?)]) -> [TempoCheck.Step] {
            values.map { .init(requested: $0.0, reported: $0.1, measured: $0.2, app: "active") }
        }
        XCTAssertTrue(TempoCheck.verdict(for: steps([(1, 1, 1), (1.1, 1.1, 1.1), (0.9, 0.9, 0.91)])).contains("works"))
        XCTAssertTrue(TempoCheck.verdict(for: steps([(1, 1, 1), (1.1, 1.1, 1), (0.9, 0.9, 1)])).contains("did not play it"))
        XCTAssertTrue(TempoCheck.verdict(for: steps([(1, 1, 1), (1.1, 1, 1), (0.9, 1, 1)])).contains("refused"))
        XCTAssertTrue(TempoCheck.verdict(for: steps([(1, 1, nil)])).contains("No result"))
    }

    /// The same measurement against a player known to obey.
    func testTempoCheckPassesOnPacersOwnEngine() async throws {
        let check = TempoCheck()
        let player = DemoMusicProvider(engine: AdaptiveAudioEngine())
        await check.run(track: DemoMusicProvider.demoTracks[4], on: player)
        print("PROBE tempo check \(check.steps.map { $0.measured ?? -1 })")
        XCTAssertTrue(check.passed, check.verdict ?? "no verdict")
    }

    func testEmptyLibraryExplainsItselfInsteadOfStarting() async {
        coordinator.musicSource = .local
        await coordinator.startRun()
        XCTAssertFalse(coordinator.isActive)
        XCTAssertEqual(coordinator.notice?.action, .chooseMusic)
    }

    func testSettingsSurviveRelaunch() {
        coordinator.mode = .paceMe
        coordinator.paceTargetSpm = 178
        coordinator.musicSource = .local
        let relaunched = RunCoordinator(defaults: defaults, library: coordinator.library)
        XCTAssertEqual(relaunched.mode, .paceMe)
        XCTAssertEqual(relaunched.paceTargetSpm, 178)
        XCTAssertEqual(relaunched.musicSource, .local)
        XCTAssertEqual(relaunched.providerKind, .simulator)
    }
}

@MainActor
final class LocalMusicLibraryTests: XCTestCase {
    func testImportMeasuresBpmPersistsAndPlays() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let library = LocalMusicLibrary(directory: dir)
        let song = try XCTUnwrap(Bundle.main.url(forResource: "demo-150", withExtension: "wav"))
        let junk = FileManager.default.temporaryDirectory.appendingPathComponent("junk.mp3")
        try Data("not music".utf8).write(to: junk)

        await library.importFiles([song, junk])
        XCTAssertEqual(library.items.count, 1)
        XCTAssertTrue(library.problem?.contains("junk.mp3") == true)
        let item = try XCTUnwrap(library.items.first)
        let bpm = try XCTUnwrap(item.bpm)
        print("PROBE import measured \(bpm) BPM for a 150 BPM file")
        XCTAssertLessThan([0.5, 1, 2].map { abs(bpm * $0 / 150 - 1) }.min()!, 0.01)
        XCTAssertFalse(item.needsReview)

        library.setBpm(75, for: item.id)
        let reopened = LocalMusicLibrary(directory: dir)
        XCTAssertEqual(reopened.items.first?.bpm, 75)
        XCTAssertNotNil(reopened.url(for: item.id))
        reopened.remove(id: item.id)
        XCTAssertNil(reopened.url(for: item.id))
        XCTAssertTrue(LocalMusicLibrary(directory: dir).items.isEmpty)
    }

    func testRunRecordsFromOlderBuildsStillLoad() throws {
        let old = """
        {"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","startedAt":"2026-08-17T03:00:00Z","endedAt":"2026-08-17T03:30:00Z",
        "mode":"follow_me","cadenceSource":"simulator","samples":[],"songsPlayed":[],"targetChanges":[]}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertNil(try decoder.decode(LocalRunRecord.self, from: Data(old.utf8)).activeDuration)
    }
}
