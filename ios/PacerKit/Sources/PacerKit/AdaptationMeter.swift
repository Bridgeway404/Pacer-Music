import Foundation

/// Measures how long the music takes to follow the runner: from the first
/// sensor reading that departs from the old target to the moment the audible
/// tempo is on the new one. Sensor delay before that first reading is not
/// visible to the app and is therefore not included.
public struct AdaptationMeter: Sendable {
    public struct Result: Sendable, Equatable {
        public let targetSpm: Int
        /// First departing reading → music on target.
        public let total: TimeInterval
        /// Pacer's decision → music on target.
        public let sinceDecision: TimeInterval
    }

    private let departure: Double = 4
    private let onTarget: Double = 3
    private var target: Int?
    private var departedAt: Date?
    private var pending: (target: Int, from: Date, decidedAt: Date)?

    public init() {}

    public mutating func reading(_ spm: Double, at t: Date) {
        guard spm > 0 else { return }
        guard let target else {
            if departedAt == nil { departedAt = t }
            return
        }
        if abs(spm - Double(target)) >= departure {
            if departedAt == nil { departedAt = t }
        } else {
            departedAt = nil // it was only a wobble
        }
    }

    /// The music has a new target. `byRunner` is false when the target was
    /// typed in (Pace Me), where the clock starts at the tap.
    public mutating func retargeted(to spm: Int, at t: Date, byRunner: Bool) {
        guard spm != target else { return }
        // A second change before the first was reached keeps the older start.
        let from = byRunner ? (pending?.from ?? departedAt ?? t) : t
        pending = (spm, from, t)
        target = spm
        departedAt = nil
    }

    /// Call often. Returns a result once, when the music arrives.
    public mutating func music(spm: Double?, at t: Date) -> Result? {
        guard let pending, let spm, abs(spm - Double(pending.target)) <= onTarget else { return nil }
        self.pending = nil
        return Result(
            targetSpm: pending.target,
            total: t.timeIntervalSince(pending.from),
            sinceDecision: t.timeIntervalSince(pending.decidedAt)
        )
    }

    /// A stop or pause makes the pending measurement meaningless.
    public mutating func cancel() {
        pending = nil
        departedAt = nil
    }
}

/// Works out the true playback rate from song position against the clock,
/// because a player can report a rate it does not play at.
public struct RateMeter: Sendable {
    private var points: [(position: TimeInterval, at: Date)] = []
    private let window: TimeInterval
    private let minimum: TimeInterval

    public init(window: TimeInterval = 8, minimum: TimeInterval = 4) {
        self.window = window
        self.minimum = minimum
    }

    /// Forget the past: new song, seek, pause or a new requested rate.
    public mutating func reset() { points = [] }

    public mutating func add(position: TimeInterval, at t: Date) {
        if let last = points.last, position < last.position || t <= last.at { points = [] }
        points.append((position, t))
        points.removeAll { t.timeIntervalSince($0.at) > window }
    }

    /// Nil until enough steady playback has been observed.
    public var rate: Double? {
        guard let first = points.first, let last = points.last,
              last.at.timeIntervalSince(first.at) >= minimum else { return nil }
        // Least squares over the window evens out coarse position updates.
        let xs = points.map { $0.at.timeIntervalSince(first.at) }
        let ys = points.map { $0.position - first.position }
        let mx = xs.reduce(0, +) / Double(xs.count), my = ys.reduce(0, +) / Double(ys.count)
        let sxx = xs.reduce(0) { $0 + ($1 - mx) * ($1 - mx) }
        guard sxx > 0 else { return nil }
        return zip(xs, ys).reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) } / sxx
    }
}
