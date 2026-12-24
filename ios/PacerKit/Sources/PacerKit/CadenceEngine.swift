import Foundation

/// CadenceEngine — turns a noisy stream of raw SPM samples into a stable
/// musical target.
///
/// Design goals (see docs/ARCHITECTURE.md):
///  - Behave the same at any sensor rate. The simulator emits every 0.6 s,
///    a real iPhone pedometer roughly every 2.5–3 s (and irregularly), so
///    every constant here is expressed in seconds, not in samples.
///  - Hysteresis: ignore differences below `changeThresholdSpm`.
///  - Sustained-change detection: a meaningful change must persist for
///    `sustain` seconds before the target moves.
///  - Fine trim: a small but persistent offset is corrected slowly, so the
///    beat does not drift against the runner's feet forever.
///  - React to a real sustained pace change within ~10–15 s end to end.
///
/// The engine is fully deterministic: all time comes from sample timestamps
/// and explicit `tick(now:)` calls. It never reads the wall clock.
public struct CadenceEngineConfig: Sendable {
    /// Raw samples kept, seconds.
    public var window: TimeInterval = 15
    /// Median pre-filter: samples from the last `medianSpan` seconds…
    public var medianSpan: TimeInterval = 3
    /// …but never fewer than this many (if available), nor more than `medianMax`.
    public var medianMin: Int = 3
    public var medianMax: Int = 7
    /// Time constant of the EMA applied to the median-filtered signal, seconds.
    public var emaTau: TimeInterval = 1.7
    /// Minimum |smoothed − target| (SPM) considered a real change.
    public var changeThresholdSpm: Double = 4
    /// How long a candidate change must persist before we retarget, seconds.
    public var sustain: TimeInterval = 5
    /// Smaller offsets than `changeThresholdSpm` but at least this large…
    public var trimThresholdSpm: Double = 2.5
    /// …are corrected after persisting this long, seconds.
    public var trimSustain: TimeInterval = 12
    /// Samples and elapsed time required before the first target locks.
    public var minSamplesForLock: Int = 3
    public var minLockDuration: TimeInterval = 2.4
    /// Zero-cadence readings must persist this long to count as a stop, seconds.
    public var stopConfirm: TimeInterval = 2
    /// Silence ⇒ stopped. Scales with the observed sample interval between
    /// these bounds so a slow sensor is never mistaken for a stopped runner.
    public var minStopTimeout: TimeInterval = 6
    public var maxStopTimeout: TimeInterval = 12
    /// Raw samples outside [minValidSpm, maxValidSpm] are discarded (0 = stop signal).
    public var minValidSpm: Double = 40
    public var maxValidSpm: Double = 240

    public init() {}
}

public enum CadenceEngineState: String, Sendable {
    /// Never received a sample.
    case idle
    /// Receiving samples, no target locked yet.
    case acquiring
    /// Target established.
    case locked
    /// Runner stopped (no/zero samples).
    case stopped
}

public struct CadenceDecision: Sendable, Equatable {
    public enum Kind: String, Sendable {
        case initialLock = "initial_lock"
        case retarget
        case stop
        case resume
    }

    public let at: Date
    public let kind: Kind
    public let targetSpm: Int?
    public let previousTargetSpm: Int?
    public let reason: String
}

public struct CadenceEngineUpdate: Sendable {
    public let at: Date
    public let rawSpm: Double?
    public let smoothedSpm: Double?
    public let targetSpm: Int?
    public let state: CadenceEngineState
    /// Present only on the updates where a decision was made.
    public let decision: CadenceDecision?
    /// Candidate retarget in progress (for diagnostics UI).
    public let pending: (candidateSpm: Int, since: TimeInterval)?
}

public final class CadenceEngine {
    public let config: CadenceEngineConfig

    private var window: RollingWindow
    private var ema: Double?
    private var smoothed: Double?
    private var target: Int?
    private var state: CadenceEngineState = .idle
    /// Start of the current run of same-direction offsets beyond each threshold.
    private var pendingSince: Date?
    private var trimSince: Date?
    private var offsetSign = 0
    private var zeroSince: Date?
    private var lastSampleAt: Date?
    private var firstMovingAt: Date?
    private var sampleCount = 0
    private var intervals: [TimeInterval] = []
    private var lastRaw: Double?

    public init(config: CadenceEngineConfig = CadenceEngineConfig()) {
        self.config = config
        self.window = RollingWindow(window: config.window)
    }

    public var currentState: CadenceEngineState { state }
    public var currentTarget: Int? { target }
    public var currentSmoothed: Double? { smoothed }

    /// Feed one raw sample. Returns the resulting engine view.
    @discardableResult
    public func addSample(_ sample: CadenceSample) -> CadenceEngineUpdate {
        let now = sample.capturedAt

        // Zero SPM is an explicit "no steps" signal. One stray zero is not a
        // stop — pausing the music on a sensor hiccup is worse than waiting.
        if sample.spm <= 0 {
            lastSampleAt = now
            let since = zeroSince ?? now
            zeroSince = since
            if now.timeIntervalSince(since) >= config.stopConfirm {
                return handleStop(now: now, reason: "no steps detected")
            }
            return snapshot(at: now, decision: nil)
        }

        // Discard physically implausible readings entirely.
        guard sample.spm.isFinite,
              sample.spm >= config.minValidSpm, sample.spm <= config.maxValidSpm else {
            return snapshot(at: now, decision: nil)
        }

        let previousAt = window.newestTimestamp
        if let previousAt, now <= previousAt {
            return snapshot(at: now, decision: nil) // duplicate or out-of-order delivery
        }
        if let previousAt {
            intervals.append(now.timeIntervalSince(previousAt))
            if intervals.count > 8 { intervals.removeFirst() }
        }

        zeroSince = nil
        lastRaw = sample.spm
        lastSampleAt = now
        sampleCount += 1
        if firstMovingAt == nil { firstMovingAt = now }
        window.push(t: now, value: sample.spm)

        // Median pre-filter kills single-sample spikes; EMA smooths the rest.
        if let med = Filters.median(medianInputs(now: now)) {
            let dt = previousAt.map { now.timeIntervalSince($0) } ?? 0
            let alpha = 1 - exp(-dt / config.emaTau)
            ema = Filters.emaStep(previous: ema, next: med, alpha: alpha)
            smoothed = ema
        }

        var decision: CadenceDecision?

        if state == .idle || state == .stopped {
            let wasStopped = state == .stopped
            state = .acquiring
            if wasStopped {
                decision = makeDecision(at: now, kind: .resume, previous: target, reason: "cadence resumed after stop")
            }
        }

        if state == .acquiring {
            if sampleCount >= config.minSamplesForLock,
               let firstMovingAt, now.timeIntervalSince(firstMovingAt) >= config.minLockDuration - 0.001,
               let smoothed {
                let locked = Int(smoothed.rounded())
                let previous = target
                target = locked
                state = .locked
                clearPending()
                decision = makeDecision(
                    at: now,
                    kind: .initialLock,
                    previous: previous,
                    reason: "locked initial cadence at \(locked) SPM after \(sampleCount) samples"
                )
            }
            return snapshot(at: now, decision: decision)
        }

        // state == .locked: hysteresis + sustained-change detection.
        guard let smoothedValue = smoothed, let currentTarget = target else {
            return snapshot(at: now, decision: decision)
        }
        let diff = smoothedValue - Double(currentTarget)
        let sign = diff > 0 ? 1 : -1
        if sign != offsetSign { clearPending() }
        offsetSign = sign

        pendingSince = abs(diff) >= config.changeThresholdSpm ? (pendingSince ?? now) : nil
        trimSince = abs(diff) >= config.trimThresholdSpm ? (trimSince ?? now) : nil

        let isChange = pendingSince.map { now.timeIntervalSince($0) >= config.sustain } ?? false
        let isTrim = trimSince.map { now.timeIntervalSince($0) >= config.trimSustain } ?? false
        if isChange || isTrim {
            target = Int(smoothedValue.rounded())
            clearPending()
            decision = makeDecision(
                at: now,
                kind: .retarget,
                previous: currentTarget,
                reason: String(
                    format: "%@: smoothed %.1f SPM vs target %d SPM",
                    isChange ? "sustained change" : "fine trim", smoothedValue, currentTarget
                )
            )
        }

        return snapshot(at: now, decision: decision)
    }

    /// Advance wall time without a sample (drive from a UI timer).
    /// Detects the "runner stopped producing samples" case.
    @discardableResult
    public func tick(now: Date) -> CadenceEngineUpdate {
        // A zero reading followed by nothing: don't wait out the full silence.
        if let zeroSince, state != .stopped, state != .idle,
           now.timeIntervalSince(zeroSince) >= max(config.stopConfirm, typicalInterval * 1.2) {
            return handleStop(now: now, reason: "no steps detected")
        }
        if let last = lastSampleAt,
           state != .stopped, state != .idle,
           now.timeIntervalSince(last) >= stopTimeout {
            return handleStop(now: now, reason: "no samples for \(Int(stopTimeout))s")
        }
        return snapshot(at: now, decision: nil)
    }

    /// No one was listening for a while (run paused, app suspended by iOS).
    /// That silence says nothing about the runner, so it must not become a stop.
    public func ignoreSilence(until now: Date) {
        if lastSampleAt != nil { lastSampleAt = now }
        zeroSince = nil
        clearPending()
    }

    /// Silence tolerated before declaring a stop, given the sensor's own rate.
    public var stopTimeout: TimeInterval {
        min(config.maxStopTimeout, max(config.minStopTimeout, typicalInterval * 3))
    }

    private var typicalInterval: TimeInterval { Filters.median(intervals) ?? 0 }

    private func medianInputs(now: Date) -> [Double] {
        let recent = window.values(since: now.addingTimeInterval(-config.medianSpan))
        let count = min(config.medianMax, max(config.medianMin, recent.count))
        return window.lastValues(count)
    }

    private func clearPending() {
        pendingSince = nil
        trimSince = nil
        offsetSign = 0
    }

    public func reset() {
        window.clear()
        ema = nil
        smoothed = nil
        target = nil
        state = .idle
        clearPending()
        zeroSince = nil
        firstMovingAt = nil
        intervals = []
        lastSampleAt = nil
        sampleCount = 0
        lastRaw = nil
    }

    private func handleStop(now: Date, reason: String) -> CadenceEngineUpdate {
        var decision: CadenceDecision?
        if state != .stopped, state != .idle {
            state = .stopped
            clearPending()
            zeroSince = nil
            firstMovingAt = nil
            lastRaw = nil
            window.clear()
            ema = nil
            smoothed = nil
            sampleCount = 0
            // Keep `target` so music can hold tempo briefly; the orchestrator
            // decides whether to pause playback on stop.
            decision = makeDecision(at: now, kind: .stop, previous: target, reason: reason)
        }
        return snapshot(at: now, decision: decision)
    }

    private func makeDecision(
        at: Date, kind: CadenceDecision.Kind, previous: Int?, reason: String
    ) -> CadenceDecision {
        CadenceDecision(at: at, kind: kind, targetSpm: target, previousTargetSpm: previous, reason: reason)
    }

    private func snapshot(at: Date, decision: CadenceDecision?) -> CadenceEngineUpdate {
        var pending: (candidateSpm: Int, since: TimeInterval)?
        if let pendingSince, let smoothed {
            pending = (candidateSpm: Int(smoothed.rounded()), since: at.timeIntervalSince(pendingSince))
        }
        return CadenceEngineUpdate(
            at: at,
            rawSpm: lastRaw,
            smoothedSpm: smoothed,
            targetSpm: target,
            state: state,
            decision: decision,
            pending: pending
        )
    }
}
