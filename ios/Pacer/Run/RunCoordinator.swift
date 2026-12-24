import Foundation
import PacerKit

/// Which cadence source drives the run.
enum CadenceProviderKind: String, CaseIterable, Identifiable {
    case coreMotion = "iPhone Motion"
    case simulator = "Simulator"
    case tap = "Manual Tap"

    var id: String { rawValue }

    /// The real sensor wherever there is one. (The simulated runner used to
    /// be the default everywhere, including on an actual run.)
    static var standard: CadenceProviderKind { CoreMotionCadenceProvider.isAvailable ? .coreMotion : .simulator }

    var source: CadenceSource {
        switch self {
        case .coreMotion: .coreMotion
        case .simulator: .simulator
        case .tap: .tap
        }
    }
}

/// Which music source plays.
enum MusicSourceKind: String, CaseIterable, Identifiable {
    case demo = "Pacer Beats"
    case local = "My Music"
    case appleMusic = "Apple Music"

    var id: String { rawValue }
}

/// How the music currently relates to the runner — drives the status pill.
enum MusicSyncState: String {
    case ready = "Ready"
    case finding = "Finding your stride"
    case matching = "On your beat"
    case speedingUp = "Speeding up"
    case slowingDown = "Slowing down"
    case natural = "Natural tempo"
    case standing = "Standing by"
    case paused = "Paused"
}

/// Something the runner should know, with a way to fix it when there is one.
struct RunNotice: Equatable {
    enum Action: Equatable { case openSettings, chooseMusic }
    /// Decides when the notice has served its purpose and disappears.
    enum Topic: Equatable { case general, playback, cadence }
    var text: String
    var action: Action?
    var topic: Topic = .general
}

struct DiagnosticsEvent: Identifiable {
    let id = UUID()
    let at: Date
    let text: String
}

/// RunCoordinator — wires a run together.
///
///     CadenceProvider → CadenceEngine → MusicDirector → MusicProvider
///                              └→ SessionRecorder / RunLog
///
/// Every decision is made in PacerKit; this class connects platform services
/// and exposes observable state to SwiftUI.
@MainActor
@Observable
final class RunCoordinator {
    enum RunState: String { case idle, running, paused, ended }

    // MARK: Configuration (persisted)
    var mode: RunMode = .followMe {
        didSet { if mode != oldValue { modeChanged() } }
    }
    var providerKind: CadenceProviderKind = .standard {
        didSet { defaults.set(providerKind.rawValue, forKey: "cadenceSource") }
    }
    var musicSource: MusicSourceKind = .demo {
        // The UI locks this during a run: queued commands belong to one player.
        didSet { if musicSource != oldValue { musicSourceChanged() } }
    }
    /// Pace Me target.
    var paceTargetSpm: Int = 165 {
        didSet { if paceTargetSpm != oldValue { paceTargetChanged() } }
    }
    /// Records a CSV of every run for debugging. On in this test build.
    var recordsDiagnostics = true {
        didSet { defaults.set(recordsDiagnostics, forKey: "recordsDiagnostics") }
    }
    /// See BackgroundKeeper.
    var keepsAwakeWhenLocked = false {
        didSet { defaults.set(keepsAwakeWhenLocked, forKey: "keepsAwakeWhenLocked") }
    }
    private(set) var applePlaylistID: String?
    private(set) var applePlaylistName: String?

    // MARK: Live state
    private(set) var runState: RunState = .idle
    private(set) var isStarting = false
    private(set) var isEnding = false
    private(set) var rawSpm: Double?
    private(set) var smoothedSpm: Double?
    private(set) var engineTargetSpm: Int?
    private(set) var engineState: CadenceEngineState = .idle
    private(set) var elapsed: TimeInterval = 0
    private(set) var diagnostics: [DiagnosticsEvent] = []
    private(set) var beatPulse: Int = 0
    private(set) var notice: RunNotice?
    private(set) var lastSummary: SessionRecorder.Summary?
    private(set) var lastLogURL: URL?
    /// Most recent time from a change of pace to matching music, seconds.
    private(set) var lastLatency: TimeInterval?
    /// How long iOS kept Pacer frozen during this run, seconds.
    private(set) var suspendedTime: TimeInterval = 0
    /// Playback rate worked out from the song position; nil until known.
    private(set) var measuredRate: Double?

    // MARK: Music state
    private(set) var trackPool: [PacerTrack] = []
    private(set) var currentTrack: PacerTrack?
    private(set) var upNext: [RankedTrack] = []
    private(set) var isMusicPlaying = false
    private(set) var plan: TempoPlan?
    /// Playback rate sounding right now.
    private(set) var audibleRate: Double = 1

    var isActive: Bool { runState == .running || runState == .paused }

    /// The cadence the music aims at; nil while Follow Me is still listening.
    var musicalTargetSpm: Int? { mode == .paceMe ? paceTargetSpm : engineTargetSpm }

    /// The cadence the audible music invites right now.
    var audibleSpm: Double? {
        guard isMusicPlaying, let plan else { return nil }
        // For a player Pacer does not control, trust what was measured over
        // what the player claims.
        let rate = musicSource == .appleMusic ? (measuredRate ?? audibleRate) : audibleRate
        return plan.sourceBpm * rate * plan.multiplier
    }

    /// Pace Me helper: signed gap between target and current cadence.
    var paceGapSpm: Int? {
        guard mode == .paceMe, let smoothedSpm, smoothedSpm > 0 else { return nil }
        return paceTargetSpm - Int(smoothedSpm.rounded())
    }

    var syncState: MusicSyncState {
        guard isActive else { return .ready }
        guard runState == .running, isMusicPlaying else { return .paused }
        if engineState == .stopped { return .standing }
        guard let target = musicalTargetSpm else { return .finding }
        guard let audibleSpm else { return .natural }
        let gap = audibleSpm - Double(target)
        if abs(gap) <= 3 { return .matching }
        // Cannot get closer with this track: say so rather than "speeding up".
        if let plan, abs(audibleSpm - plan.perceivedSpm) < 1 { return .natural }
        return gap < 0 ? .speedingUp : .slowingDown
    }

    // MARK: Internals
    private let defaults: UserDefaults
    private var engine = CadenceEngine()
    private var director: MusicDirector?
    private var recorder: SessionRecorder?
    private var runLog: RunLog?
    private var recordID = UUID()
    private var provider: (any CadenceProviding)?
    private var consumeTask: Task<Void, Never>?
    private var ticker: Timer?
    private var beatTimer: Timer?
    private var secondsSinceSave = 0
    private var playFailures = 0
    private var latencyMeter = AdaptationMeter()
    private var meteredTarget: Int?
    private var rateMeter = RateMeter()
    private var rateMeterHoldUntil = Date.distantPast
    private var ignoredRateSeconds = 0
    private var lastTickAt: Date?
    private var queuedNextID: String?
    private var loggedOutput = ""
    /// Commands run strictly one after another; `play` can take seconds on a
    /// streaming source and a later tempo change must not overtake it.
    private var commandChain: Task<Void, Never>?

    let library: LocalMusicLibrary
    let tapProvider = ManualTapCadenceProvider()
    let simulatorProvider = SimulatedCadenceProvider()
    @ObservationIgnored private let audioEngine = AdaptiveAudioEngine()
    @ObservationIgnored private lazy var demoProvider = DemoMusicProvider(engine: audioEngine)
    @ObservationIgnored private lazy var localProvider = LocalMusicProvider(engine: audioEngine, library: library)
    @ObservationIgnored private lazy var appleProvider = AppleMusicProvider()
    @ObservationIgnored private lazy var keeper = BackgroundKeeper()
    let tempoCheck = TempoCheck()
    @ObservationIgnored private lazy var remote = NowPlayingController(coordinator: self)

    var activeMusicProvider: any MusicProviding {
        switch musicSource {
        case .demo: demoProvider
        case .local: localProvider
        case .appleMusic: appleProvider
        }
    }

    init(defaults: UserDefaults = .standard, library: LocalMusicLibrary? = nil) {
        self.defaults = defaults
        self.library = library ?? LocalMusicLibrary()
        if let saved = defaults.string(forKey: "runMode").flatMap(RunMode.init(rawValue:)) { mode = saved }
        if let saved = defaults.string(forKey: "musicSource").flatMap(MusicSourceKind.init(rawValue:)) {
            musicSource = saved
        }
        if let saved = defaults.string(forKey: "cadenceSource").flatMap(CadenceProviderKind.init(rawValue:)) {
            providerKind = saved
        }
        let pace = defaults.integer(forKey: "paceTargetSpm")
        if (120...200).contains(pace) { paceTargetSpm = pace }
        recordsDiagnostics = defaults.object(forKey: "recordsDiagnostics") as? Bool ?? true
        keepsAwakeWhenLocked = defaults.bool(forKey: "keepsAwakeWhenLocked")
        applePlaylistID = defaults.string(forKey: "applePlaylistID")
        applePlaylistName = defaults.string(forKey: "applePlaylistName")
    }

    // MARK: - Run lifecycle

    func startRun() async {
        guard !isActive, !isStarting, !isEnding, !tempoCheck.isRunning else { return }
        isStarting = true
        defer { isStarting = false }
        notice = nil
        lastSummary = nil
        lastLogURL = nil
        engine = CadenceEngine()
        rawSpm = nil
        smoothedSpm = nil
        engineTargetSpm = nil
        engineState = .idle
        elapsed = 0
        diagnostics = []
        playFailures = 0
        latencyMeter = AdaptationMeter()
        meteredTarget = nil
        lastLatency = nil
        suspendedTime = 0
        lastTickAt = nil
        queuedNextID = nil
        loggedOutput = ""
        resetRateMeter()

        guard await loadTrackPool() else { return }

        // Pace Me does not need a sensor to be useful; Follow Me does.
        var cadenceNotice: RunNotice?
        do {
            try await startCadence()
        } catch {
            cadenceNotice = notice(for: error, topic: .cadence)
            log("error: cadence unavailable: \(error.localizedDescription)")
            guard mode == .paceMe else {
                notice = cadenceNotice
                return
            }
        }

        let now = Date()
        recordID = UUID()
        recorder = SessionRecorder(
            startedAt: now, mode: mode,
            requestedTargetSpm: mode == .paceMe ? paceTargetSpm : nil,
            cadenceSource: providerKind.source
        )
        runLog = recordsDiagnostics ? RunLog(startedAt: now) : nil
        var director = MusicDirector(
            mode: mode, paceTargetSpm: paceTargetSpm, warmupSpm: warmupSpm,
            limits: activeMusicProvider.capabilities.limits
        )
        director.setPool(trackPool)
        self.director = director

        activeMusicProvider.onEvent = { [weak self] in self?.handle(musicEvent: $0) }
        runState = .running
        notice = cadenceNotice
        log("run started: \(mode.displayName), \(providerKind.rawValue), \(musicSource.rawValue)")
        log("\(DeviceInfo.line), battery \(DeviceInfo.battery), locked-screen helper \(keepsAwakeWhenLocked ? "on" : "off"), "
            + "tempo change \(activeMusicProvider.capabilities.limits.allowsChange ? "allowed" : "off")")
        if keepsAwakeWhenLocked {
            keeper.onProblem = { [weak self] in
                self?.notice = RunNotice(text: $0, action: .openSettings)
                self?.log("error: \($0)")
            }
            keeper.start()
        }
        appleProvider.onLog = { [weak self] in self?.log($0) }
        startTicker()
        startBeatClock()
        remote.activate()
        direct { $0.start(now: now) }
    }

    func endRun() async {
        guard isActive, !isEnding else { return }
        // Start stays blocked until everything below is finished; otherwise
        // a quick new run would be stopped by the tail of the old one.
        isEnding = true
        defer { isEnding = false }
        let now = Date()
        stopCadence()
        ticker?.invalidate()
        ticker = nil
        beatTimer?.invalidate()
        beatTimer = nil
        log("run ended, battery \(DeviceInfo.battery)")
        runState = .ended
        director = nil

        // The run is saved before anything that can be slow.
        if let recorder {
            let summary = recorder.summary(endedAt: now)
            lastLogURL = writeLog()
            if let average = summary.averageCadence, summary.activeDuration > 120 {
                defaults.set(average, forKey: "lastAverageCadence")
            }
            saveLocally(summary)
            lastSummary = summary
        }
        recorder = nil
        runLog = nil

        await commandChain?.value
        commandChain = nil
        await activeMusicProvider.stopPlayback()
        activeMusicProvider.onEvent = nil
        remote.deactivate()
        keeper.stop()
        isMusicPlaying = false
        currentTrack = nil
        plan = nil
        if let lastSummary { await syncToCloud(lastSummary) }
    }

    func togglePause() {
        let now = Date()
        switch runState {
        case .running:
            runState = .paused
            recorder?.pause(at: now)
            latencyMeter.cancel()
            log("run paused")
            direct { $0.pauseByUser() }
        case .paused:
            runState = .running
            recorder?.resume(at: now)
            // Readings were not taken during the pause; that is not a stop.
            engine.ignoreSilence(until: now)
            log("run resumed")
            direct { $0.resumeByUser(now: now) }
        default:
            break
        }
    }

    // MARK: - Music controls

    func togglePlayback() {
        guard runState == .running else { return }
        let playing = isMusicPlaying
        direct { playing ? $0.pauseByUser() : $0.resumeByUser(now: Date()) }
    }

    func skip() {
        guard runState == .running else { return }
        direct { $0.skip(now: Date()) }
    }

    func selectApplePlaylist(_ playlist: PacerPlaylist) {
        applePlaylistID = playlist.providerPlaylistID
        applePlaylistName = playlist.name
        defaults.set(playlist.providerPlaylistID, forKey: "applePlaylistID")
        defaults.set(playlist.name, forKey: "applePlaylistName")
        trackPool = []
    }

    func setBpm(_ bpm: Double, for track: PacerTrack) {
        if track.provider == .local {
            library.setBpm(bpm, for: track.id)
        } else {
            BpmStore.shared[track.id] = bpm
        }
        trackPool = trackPool.map { $0.id == track.id ? $0.with(bpm: bpm) : $0 }
        direct { $0.updateBpm(trackID: track.id, bpm: bpm, now: Date()) }
    }

    // MARK: - Cadence

    private var warmupSpm: Int {
        let last = defaults.double(forKey: "lastAverageCadence")
        return last > 0 ? Int(min(185, max(140, last)).rounded()) : 160
    }

    private func startCadence() async throws {
        let provider: any CadenceProviding = switch providerKind {
        case .coreMotion: CoreMotionCadenceProvider()
        case .simulator: simulatorProvider
        case .tap: tapProvider
        }
        provider.onFailure = { [weak self] error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.notice = self.notice(for: error, topic: .cadence)
                self.log("error: cadence failed: \(error.localizedDescription)")
            }
        }
        try await provider.start()
        self.provider = provider
        let stream = provider.cadenceStream
        consumeTask = Task { [weak self] in
            for await sample in stream { self?.ingest(sample) }
        }
    }

    private func stopCadence() {
        provider?.stop()
        provider?.onFailure = nil
        provider = nil
        consumeTask?.cancel()
        consumeTask = nil
    }

    private func ingest(_ sample: CadenceSample) {
        guard runState == .running else { return }
        latencyMeter.reading(sample.spm, at: sample.capturedAt)
        apply(engine.addSample(sample), raw: sample.spm)
    }

    private func startTicker() {
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func tick() {
        guard isActive else { return }
        let now = Date()
        elapsed = recorder?.activeDuration(at: now) ?? 0
        audibleRate = activeMusicProvider.audibleRate
        activeMusicProvider.poll()
        noteSuspension(now: now)
        guard runState == .running else { return }
        apply(engine.tick(now: now), raw: nil)
        direct { $0.tick(now: now) }
        measure(now: now)
        refreshQueue()
        let output = DeviceInfo.output
        if output != loggedOutput {
            loggedOutput = output
            log("audio output: \(output.isEmpty ? "none" : output)")
        }
        record(kind: "tick", at: now)

        if providerKind == .coreMotion, notice == nil, engineState == .idle, elapsed > 30 {
            notice = RunNotice(text: "No steps detected yet. Keep your iPhone on you, in a pocket, belt or armband.", topic: .cadence)
        } else if engineState == .locked, notice?.topic == .cadence {
            notice = nil
        }

        secondsSinceSave += 1
        if secondsSinceSave >= 30 {
            secondsSinceSave = 0
            checkpoint(now: now)
        }
    }

    /// Timers stand still while iOS has the app suspended, so a late tick
    /// reveals it. The log then shows the gap instead of a false stop.
    private func noteSuspension(now: Date) {
        defer { lastTickAt = now }
        guard let lastTickAt else { return }
        let gap = now.timeIntervalSince(lastTickAt)
        guard gap > 4 else { return }
        engine.ignoreSilence(until: now)
        latencyMeter.cancel()
        resetRateMeter()
        if runState == .running { suspendedTime += gap }
        log(String(format: "error: iOS suspended Pacer for %.0f s", gap))
    }

    private func measure(now: Date) {
        if let target = musicalTargetSpm, target != meteredTarget {
            meteredTarget = target
            latencyMeter.retargeted(to: target, at: now, byRunner: mode == .followMe)
        }
        if engineState == .stopped { latencyMeter.cancel() }

        if isMusicPlaying, now >= rateMeterHoldUntil, let position = activeMusicProvider.position {
            rateMeter.add(position: position, at: now)
        }
        measuredRate = rateMeter.rate

        if let result = latencyMeter.music(spm: audibleSpm, at: now) {
            lastLatency = result.total
            log(String(
                format: "adapted to %d SPM: %.1f s after the change of pace, %.1f s after the decision",
                result.targetSpm, result.total, result.sinceDecision
            ), latency: result.total)
        }
        checkTempoIsObeyed()
    }

    /// Apple's player can report a rate it does not play at. Ten seconds of
    /// that and Pacer stops pretending.
    private func checkTempoIsObeyed() {
        guard musicSource == .appleMusic, let plan, abs(plan.rate - 1) > 0.04,
              director?.limits.allowsChange == true, let measuredRate, abs(measuredRate - plan.rate) > 0.04 else {
            ignoredRateSeconds = 0
            return
        }
        ignoredRateSeconds += 1
        if ignoredRateSeconds >= 10 {
            log(String(format: "error: asked for rate %.2f, measured %.2f", plan.rate, measuredRate))
            handle(musicEvent: .tempoControlLost)
        }
    }

    private func resetRateMeter(hold: TimeInterval = 0) {
        rateMeter.reset()
        measuredRate = nil
        ignoredRateSeconds = 0
        rateMeterHoldUntil = Date().addingTimeInterval(hold)
    }

    /// A streaming player plays on from its own queue, so that queue must
    /// always begin with the song that fits now.
    private func refreshQueue() {
        guard let next = upNext.first?.track, next.id != queuedNextID else { return }
        queuedNextID = next.id
        enqueue { await $0.activeMusicProvider.upcomingChanged($0.upNext.map(\.track)) }
    }

    private func enqueue(_ work: @escaping @MainActor (RunCoordinator) async -> Void) {
        let previous = commandChain
        commandChain = Task { [weak self] in
            await previous?.value
            guard let self, self.isActive else { return }
            await work(self)
        }
    }

    private func record(
        kind: String, at t: Date, raw: Double? = nil, latency: Double? = nil, event: String = ""
    ) {
        guard runLog != nil else { return }
        runLog?.append(.init(
            kind: kind, raw: raw, smoothed: smoothedSpm, targetSpm: musicalTargetSpm, musicSpm: audibleSpm,
            song: currentTrack?.name, songBpm: currentTrack?.bpm,
            requestedRate: isMusicPlaying ? (plan?.rate ?? 1) : nil,
            reportedRate: isMusicPlaying ? activeMusicProvider.audibleRate : nil,
            measuredRate: isMusicPlaying ? measuredRate : nil,
            latency: latency, state: engineState.rawValue, app: DeviceInfo.appState, event: event
        ), at: t)
    }

    private func apply(_ update: CadenceEngineUpdate, raw: Double?) {
        rawSpm = update.rawSpm
        smoothedSpm = update.smoothedSpm
        engineTargetSpm = update.targetSpm
        engineState = update.state

        if let raw {
            recorder?.recordSample(t: update.at, raw: raw, smoothed: update.smoothedSpm, musicSpm: audibleSpm)
            record(kind: "reading", at: update.at, raw: raw)
        }
        if let decision = update.decision {
            recorder?.recordDecision(decision)
            log("cadence \(decision.kind.rawValue): \(decision.reason)")
            direct { $0.handle(decision, now: update.at) }
        }
    }

    // MARK: - Director

    /// Let the director decide, mirror its state, then carry out its commands.
    private func direct(_ decide: (inout MusicDirector) -> [MusicCommand]) {
        guard var director else { return }
        let commands = decide(&director)
        self.director = director
        if currentTrack != director.currentTrack { currentTrack = director.currentTrack }
        if isMusicPlaying != director.isPlaying { isMusicPlaying = director.isPlaying }
        if plan != director.plan { plan = director.plan }
        if upNext.map(\.id) != director.upNext.map(\.id) || upNext.first?.match != director.upNext.first?.match {
            upNext = director.upNext
        }
        guard !commands.isEmpty else { return }

        let upcoming = director.upNext.map(\.track)
        enqueue { for command in commands { await $0.perform(command, upcoming: upcoming) } }
    }

    private func perform(_ command: MusicCommand, upcoming: [PacerTrack]) async {
        guard isActive else { return }
        let music = activeMusicProvider
        switch command {
        case .play(let track, let plan, let reason):
            do {
                queuedNextID = upcoming.first?.id
                try await music.play(track: track, rate: plan?.rate ?? 1, upcoming: upcoming)
                resetRateMeter(hold: 1)
                playFailures = 0
                if notice?.topic == .playback { notice = nil }
                recorder?.recordSongStart(t: Date(), trackID: track.id, name: track.name, artist: track.artist)
                log("playing \(track.name) at \(Self.describe(plan)) (\(reason))")
            } catch {
                playFailures += 1
                log("error: could not play \(track.name): \(error.localizedDescription)")
                if playFailures >= 3 {
                    // Not the track's fault (no subscription, no network, …):
                    // don't burn through the whole playlist.
                    notice = RunNotice(text: "Music could not start: \(error.localizedDescription) End the run to pick other music.", topic: .playback)
                    direct { $0.pauseByUser() }
                } else {
                    direct { $0.playbackFailed(trackID: track.id, now: Date()) }
                }
            }
        case .setTempo(let plan, let ramp, let reason):
            await music.setRate(plan.rate, ramp: ramp)
            resetRateMeter(hold: ramp + 0.5)
            log("tempo to \(Self.describe(plan)) (\(reason))")
        case .duck:
            music.setDucked(true)
            log("runner stopped, music lowered")
        case .unduck:
            music.setDucked(false)
        case .pause:
            await music.pause()
            resetRateMeter()
            log("music paused")
        case .resume:
            do {
                try await music.resume()
                if let plan = director?.plan, abs(plan.rate - music.audibleRate) > 0.005 {
                    await music.setRate(plan.rate, ramp: 1.5)
                }
                resetRateMeter(hold: 2)
                if notice?.topic == .playback { notice = nil }
                log("music resumed")
            } catch {
                log("error: could not resume: \(error.localizedDescription)")
                notice = RunNotice(text: "Music could not resume. Press play to try again.", topic: .playback)
                direct { $0.pauseByUser() }
            }
        case .exhausted:
            notice = RunNotice(text: "None of these songs could be played. End the run to pick other music.")
            log("error: no playable track left")
        }
        audibleRate = music.audibleRate
        remote.update()
    }

    private func handle(musicEvent event: MusicEvent) {
        let now = Date()
        switch event {
        case .trackEnding:
            direct { $0.trackFinished(now: now) }
        case .advanced(let track):
            let known = trackPool.first { $0.id == track.id } ?? track
            recorder?.recordSongStart(t: now, trackID: known.id, name: known.name, artist: known.artist)
            log("queue moved on to \(known.name)")
            direct { $0.adopt(known, now: now) }
            // Also covers a song without a BPM, which must play untouched.
            resetRateMeter(hold: 1)
            let rate = plan?.rate ?? 1
            enqueue { await $0.activeMusicProvider.setRate(rate, ramp: 0) }
        case .interrupted:
            log("audio interrupted")
            direct { $0.interruptionBegan(); return [] }
        case .interruptionEnded(let shouldResume):
            log("interruption ended, resume=\(shouldResume)")
            direct { $0.interruptionEnded(shouldResume: shouldResume) }
        case .outputLost:
            log("headphones disconnected")
            notice = RunNotice(text: "Headphones disconnected. Press play to continue.", topic: .playback)
            direct { $0.interruptionBegan(); return [] }
        case .pausedExternally:
            direct { _ = $0.pauseByUser(); return [] }
        case .resumedExternally:
            if notice?.topic == .playback { notice = nil }
            // Already playing; only the tempo may be out of date.
            direct { _ = $0.resumeByUser(now: now); return [] }
            resetRateMeter(hold: 1)
            let rate = plan?.rate ?? 1
            enqueue { await $0.activeMusicProvider.setRate(rate, ramp: 1.5) }
        case .tempoControlLost:
            log("error: player ignored the tempo change")
            notice = RunNotice(text: "Apple Music is not accepting tempo changes, so Pacer will match by choosing songs instead.")
            direct { $0.tempoControlLost(); return [] }
            resetRateMeter(hold: 1)
            enqueue { await $0.activeMusicProvider.setRate(1, ramp: 0) }
        case .failed(let why):
            notice = RunNotice(text: "Playback stopped: \(why)", topic: .playback)
            log("error: playback stopped: \(why)")
            direct { $0.interruptionBegan(); return [] }
        }
        // The lock screen must offer "play" once the music has stopped.
        remote.update()
    }

    private static func describe(_ plan: TempoPlan?) -> String {
        guard let plan else { return "natural speed, BPM unknown" }
        return String(format: "%.0f SPM, rate %.2f", plan.perceivedSpm, plan.rate)
    }

    // MARK: - Configuration changes

    private func modeChanged() {
        defaults.set(mode.rawValue, forKey: "runMode")
        guard isActive else { return }
        recorder?.recordModeChange(t: Date(), mode: mode, targetSpm: musicalTargetSpm)
        log("mode: \(mode.displayName)")
        direct { $0.setMode(mode, now: Date()) }
    }

    private func paceTargetChanged() {
        defaults.set(paceTargetSpm, forKey: "paceTargetSpm")
        guard isActive else { return }
        if mode == .paceMe { recorder?.recordUserTargetChange(t: Date(), targetSpm: paceTargetSpm) }
        direct { $0.setPaceTarget(paceTargetSpm, now: Date()) }
    }

    private func musicSourceChanged() {
        defaults.set(musicSource.rawValue, forKey: "musicSource")
        trackPool = []
        notice = nil
    }

    /// Load the tracks of the selected source. False (with a notice) if a
    /// run cannot start with it.
    @discardableResult
    func loadTrackPool() async -> Bool {
        do {
            let provider = activeMusicProvider
            let tracks: [PacerTrack]
            switch musicSource {
            case .demo, .local:
                tracks = try await provider.playlists().first?.tracks ?? []
            case .appleMusic:
                guard let applePlaylistID else {
                    notice = RunNotice(text: "Choose an Apple Music playlist first.", action: .chooseMusic)
                    return false
                }
                tracks = try await provider.tracks(inPlaylist: applePlaylistID)
            }
            var seen = Set<String>()
            trackPool = tracks.filter { seen.insert($0.id).inserted }
        } catch {
            notice = notice(for: error)
            log("could not load music: \(error.localizedDescription)")
            return false
        }
        guard !trackPool.isEmpty else {
            notice = RunNotice(
                text: musicSource == .local ? "Add some songs to My Music first." : "That playlist is empty.",
                action: .chooseMusic
            )
            return false
        }
        return true
    }

    private func notice(for error: Error, topic: RunNotice.Topic = .general) -> RunNotice {
        let denied = switch error {
        case let e as CadenceProviderError: if case .permissionDenied = e { true } else { false }
        case let e as MusicProviderError: e.needsSettings
        default: false
        }
        return RunNotice(text: error.localizedDescription, action: denied ? .openSettings : nil, topic: topic)
    }

    // MARK: - Persistence

    private var playlistName: String {
        musicSource == .appleMusic ? (applePlaylistName ?? musicSource.rawValue) : musicSource.rawValue
    }

    /// Mid-run copy, so a crash or a dead battery does not lose the run.
    private func checkpoint(now: Date) {
        guard let recorder else { return }
        try? LocalSessionStore.save(
            LocalRunRecord(id: recordID, summary: recorder.summary(endedAt: now), playlistName: playlistName)
        )
        _ = writeLog()
    }

    private func writeLog() -> URL? {
        guard let runLog else { return nil }
        return try? LocalSessionStore.saveLog(runLog.csv, id: recordID, startedAt: runLog.startedAt)
    }

    private func saveLocally(_ summary: SessionRecorder.Summary) {
        do {
            try LocalSessionStore.save(LocalRunRecord(id: recordID, summary: summary, playlistName: playlistName))
        } catch {
            notice = RunNotice(text: "Could not save this run: \(error.localizedDescription)")
        }
    }

    private func syncToCloud(_ summary: SessionRecorder.Summary) async {
        guard SupabaseService.shared.isSignedIn else { return }
        do {
            _ = try await SupabaseService.shared.saveSession(summary, playlistName: playlistName)
            LocalSessionStore.delete(id: recordID) // the cloud copy is now the one in History
        } catch {
            notice = RunNotice(text: "Cloud save failed, so the run is kept on this iPhone.")
        }
    }

    // MARK: - Trying a song before the run

    /// Play a song at normal speed, to tap along with. Never during a run.
    func preview(_ track: PacerTrack) async throws {
        guard !isActive, !tempoCheck.isRunning else { return }
        try await activeMusicProvider.play(track: track, rate: 1, upcoming: [])
    }

    func stopPreview() async {
        guard !isActive, !tempoCheck.isRunning else { return }
        await activeMusicProvider.stopPlayback()
    }

    func checkAppleTempo(with track: PacerTrack) async {
        guard !isActive, musicSource == .appleMusic else { return }
        await tempoCheck.run(track: track, on: appleProvider)
        AppleMusicProvider.tempoVerified = tempoCheck.passed
    }

    // MARK: - Helpers

    private func startBeatClock() {
        beatTimer?.invalidate()
        let spm = max(40, audibleSpm ?? Double(musicalTargetSpm ?? 160))
        let timer = Timer(timeInterval: 60 / spm, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isActive else { return }
                if self.isMusicPlaying { self.beatPulse &+= 1 }
                self.startBeatClock()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        beatTimer = timer
    }

    private func log(_ text: String, latency: TimeInterval? = nil) {
        let now = Date()
        diagnostics.append(DiagnosticsEvent(at: now, text: text))
        if diagnostics.count > 200 { diagnostics.removeFirst() }
        record(kind: "event", at: now, latency: latency, event: text)
    }
}
