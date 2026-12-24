import Foundation

/// What the playback layer should do next.
public enum MusicCommand: Sendable, Equatable {
    /// Start `track` (crossfading from whatever is audible) at `plan`'s tempo.
    /// A nil plan means the BPM is unknown: play at natural speed.
    case play(PacerTrack, plan: TempoPlan?, reason: String)
    /// Glide the current track to a new tempo.
    case setTempo(TempoPlan, ramp: TimeInterval, reason: String)
    /// Runner stopped: lower the volume but keep playing. Playing audio is
    /// also what keeps iOS running the app (and the pedometer) while locked,
    /// so a full pause at a traffic light could never notice the restart.
    case duck
    case unduck
    case pause
    case resume
    /// Nothing in the pool can be played.
    case exhausted
}

/// MusicDirector — decides what plays and how fast.
///
/// Pure state machine: run events go in, `MusicCommand`s come out. It knows
/// nothing about AVFoundation or MusicKit, so the entire adaptation loop
/// (Follow Me, Pace Me, stops, skips, failures, interruptions) is testable
/// without a device.
public struct MusicDirector: Sendable {
    public struct Config: Sendable {
        /// Never cut a song off for a better match sooner than this, seconds.
        public var minDwell: TimeInterval = 25
        /// Standing still this long pauses the music outright, seconds.
        public var stoppedPause: TimeInterval = 180
        public var upNextLength = 5
        public init() {}
    }

    public let config: Config
    public private(set) var limits: TempoLimits
    public private(set) var mode: RunMode
    public private(set) var paceTargetSpm: Int
    /// Tempo used in Follow Me until the runner's own cadence is known.
    public let warmupSpm: Int
    public private(set) var cadenceTargetSpm: Int?

    public private(set) var pool: [PacerTrack] = []
    public private(set) var currentTrack: PacerTrack?
    public private(set) var plan: TempoPlan?
    public private(set) var upNext: [RankedTrack] = []
    /// The music is meant to be audible (ignores ducking).
    public private(set) var isPlaying = false
    public private(set) var isDucked = false

    private var pausedByUser = false
    private var pausedByStop = false
    private var isInterrupted = false
    private var trackStartedAt: Date?
    private var stoppedAt: Date?
    private var recentIDs: [String] = []
    private var skippedIDs: [String] = []
    private var failedIDs: Set<String> = []

    public init(
        mode: RunMode, paceTargetSpm: Int, warmupSpm: Int = 160,
        limits: TempoLimits, config: Config = Config()
    ) {
        self.mode = mode
        self.paceTargetSpm = paceTargetSpm
        self.warmupSpm = warmupSpm
        self.limits = limits
        self.config = config
    }

    /// The cadence the music aims at right now.
    public var musicalTargetSpm: Int {
        mode == .paceMe ? paceTargetSpm : (cadenceTargetSpm ?? warmupSpm)
    }

    // MARK: Lifecycle

    public mutating func setPool(_ tracks: [PacerTrack]) {
        pool = tracks
        failedIDs = []
        refreshUpNext()
    }

    /// Music starts with the run, not after the cadence locks: a runner who
    /// pockets the phone straight away must already have audio running.
    public mutating func start(now: Date) -> [MusicCommand] {
        playNext(now: now, reason: mode == .paceMe ? "pace target" : "warm-up tempo")
    }

    // MARK: Cadence

    public mutating func handle(_ decision: CadenceDecision, now: Date) -> [MusicCommand] {
        switch decision.kind {
        case .initialLock, .retarget:
            cadenceTargetSpm = decision.targetSpm
            guard mode == .followMe else { return [] }
            return retarget(now: now, reason: decision.reason)
        case .stop:
            stoppedAt = now
            guard isPlaying, !isDucked else { return [] }
            isDucked = true
            return [.duck]
        case .resume:
            stoppedAt = nil
            var commands: [MusicCommand] = []
            if isDucked {
                isDucked = false
                commands.append(.unduck)
            }
            if pausedByStop, !pausedByUser, !isInterrupted {
                isPlaying = true
                commands.append(.resume)
            }
            pausedByStop = false
            return commands
        }
    }

    /// Call about once a second.
    public mutating func tick(now: Date) -> [MusicCommand] {
        if let stoppedAt, isPlaying, now.timeIntervalSince(stoppedAt) >= config.stoppedPause {
            isPlaying = false
            pausedByStop = true
            return [.pause]
        }
        // A track switch that was held back by the dwell time.
        if isPlaying, stoppedAt == nil, let plan, !plan.reachesTarget, let better = switchCandidate(now: now) {
            return play(better, now: now, reason: "better match for \(musicalTargetSpm) SPM")
        }
        return []
    }

    // MARK: Runner input

    public mutating func setMode(_ newMode: RunMode, now: Date) -> [MusicCommand] {
        guard newMode != mode else { return [] }
        mode = newMode
        return retarget(now: now, reason: "switched to \(newMode.displayName)")
    }

    public mutating func setPaceTarget(_ spm: Int, now: Date) -> [MusicCommand] {
        guard spm != paceTargetSpm else { return [] }
        paceTargetSpm = spm
        guard mode == .paceMe else { return [] }
        return retarget(now: now, reason: "pace target \(spm) SPM")
    }

    public mutating func skip(now: Date) -> [MusicCommand] {
        if let currentTrack { skippedIDs.append(currentTrack.id) }
        return playNext(now: now, reason: "skipped")
    }

    public mutating func pauseByUser() -> [MusicCommand] {
        pausedByUser = true
        guard isPlaying else { return [] }
        isPlaying = false
        return [.pause]
    }

    public mutating func resumeByUser(now: Date) -> [MusicCommand] {
        pausedByUser = false
        pausedByStop = false
        isInterrupted = false
        // Pressing play outranks the "standing still" timeout: start it anew.
        if stoppedAt != nil { stoppedAt = now }
        guard !isPlaying else { return [] }
        guard currentTrack != nil else { return playNext(now: now, reason: "play pressed") }
        isPlaying = true
        return [.resume]
    }

    // MARK: Playback feedback

    public mutating func trackFinished(now: Date) -> [MusicCommand] {
        playNext(now: now, reason: "previous track ended")
    }

    /// The player moved to `track` by itself (a streaming queue advancing).
    public mutating func adopt(_ track: PacerTrack, now: Date) -> [MusicCommand] {
        guard track.id != currentTrack?.id else { return [] }
        didStart(track, now: now)
        guard let plan, limits.allowsChange else { return [] }
        return [.setTempo(plan, ramp: 0, reason: "next track")]
    }

    public mutating func playbackFailed(trackID: String, now: Date) -> [MusicCommand] {
        failedIDs.insert(trackID)
        if currentTrack?.id == trackID { currentTrack = nil }
        return playNext(now: now, reason: "previous track could not be played")
    }

    /// Phone call, Siri, another app, headphones unplugged.
    public mutating func interruptionBegan() {
        guard isPlaying else { return }
        isInterrupted = true
        isPlaying = false
    }

    public mutating func interruptionEnded(shouldResume: Bool) -> [MusicCommand] {
        guard isInterrupted else { return [] }
        guard shouldResume, !pausedByUser else { return [] }
        isInterrupted = false
        guard !pausedByStop else { return [] }
        isPlaying = true
        return [.resume]
    }

    /// The source turned out not to honour tempo changes.
    public mutating func tempoControlLost() {
        limits = .fixed
        replan()
        refreshUpNext()
    }

    /// The runner corrected the BPM of a track.
    public mutating func updateBpm(trackID: String, bpm: Double?, now: Date) -> [MusicCommand] {
        pool = pool.map { $0.id == trackID ? $0.with(bpm: bpm) : $0 }
        guard let current = currentTrack, current.id == trackID else {
            refreshUpNext()
            return []
        }
        currentTrack = current.with(bpm: bpm)
        return retarget(now: now, reason: "BPM corrected")
    }

    // MARK: Decisions

    private mutating func retarget(now: Date, reason: String) -> [MusicCommand] {
        let before = plan
        replan()
        refreshUpNext()
        guard isPlaying, let plan else { return [] }
        if !plan.reachesTarget, let better = switchCandidate(now: now) {
            return play(better, now: now, reason: "\(reason) — out of range for this track")
        }
        guard limits.allowsChange, plan != before else { return [] }
        // Bigger changes glide longer (1.5–5 s) so they feel like the song
        // accelerating with the runner, not like a tape being grabbed.
        let delta = abs(plan.perceivedSpm - (before?.perceivedSpm ?? plan.perceivedSpm))
        return [.setTempo(plan, ramp: min(5, max(1.5, delta * 0.25)), reason: reason)]
    }

    private mutating func replan() {
        plan = TempoPlan.make(
            targetSpm: Double(musicalTargetSpm), sourceBpm: currentTrack?.bpm, limits: limits
        )
    }

    /// A track worth interrupting the current one for: it reaches the target,
    /// the current one cannot, and the current one has had its minimum time.
    private func switchCandidate(now: Date) -> PacerTrack? {
        if let trackStartedAt, now.timeIntervalSince(trackStartedAt) < config.minDwell { return nil }
        guard let next = upNext.first?.track, plan(for: next)?.reachesTarget == true else { return nil }
        return next
    }

    private func plan(for track: PacerTrack) -> TempoPlan? {
        TempoPlan.make(targetSpm: Double(musicalTargetSpm), sourceBpm: track.bpm, limits: limits)
    }

    private mutating func playNext(now: Date, reason: String) -> [MusicCommand] {
        refreshUpNext()
        if let next = upNext.first?.track {
            return play(next, now: now, reason: reason)
        }
        // One-track playlist: repeat it rather than run in silence.
        if let only = currentTrack, !failedIDs.contains(only.id) {
            return play(only, now: now, reason: "\(reason) — only track available")
        }
        currentTrack = nil
        plan = nil
        isPlaying = false
        return [.exhausted]
    }

    private mutating func play(_ track: PacerTrack, now: Date, reason: String) -> [MusicCommand] {
        didStart(track, now: now)
        isPlaying = true
        pausedByUser = false
        pausedByStop = false
        isInterrupted = false
        return [.play(track, plan: plan, reason: reason)]
    }

    private mutating func didStart(_ track: PacerTrack, now: Date) {
        currentTrack = track
        trackStartedAt = now
        recentIDs.append(track.id)
        if recentIDs.count > 10 { recentIDs.removeFirst() }
        replan()
        refreshUpNext()
    }

    private mutating func refreshUpNext() {
        var context = SequencerContext(
            targetSpm: Double(musicalTargetSpm),
            currentTrack: currentTrack,
            recentlyPlayedIDs: recentIDs,
            skippedIDs: skippedIDs
        )
        context.excludedIDs = failedIDs
        let all = Sequencer.rankTracks(pool, context: context)
        // A skipped song only comes back once nothing else is left.
        var ranked = all.filter { !skippedIDs.contains($0.track.id) }
            + all.filter { skippedIDs.contains($0.track.id) }
        // Among fresh tracks, one that can be stretched onto the target beats
        // one that is merely close.
        let stale = Set(recentIDs.suffix(3)).union(skippedIDs)
        if let best = ranked.firstIndex(where: {
            !stale.contains($0.track.id) && plan(for: $0.track)?.reachesTarget == true
        }) {
            ranked.insert(ranked.remove(at: best), at: 0)
        }
        upNext = Array(ranked.prefix(config.upNextLength))
    }
}
