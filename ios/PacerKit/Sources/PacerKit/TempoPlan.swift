import Foundation

/// How far a source may be stretched before it stops sounding like music.
public struct TempoLimits: Sendable, Equatable {
    public var minRate: Double
    public var maxRate: Double

    public init(minRate: Double, maxRate: Double) {
        self.minRate = minRate
        self.maxRate = maxRate
    }

    /// Files Pacer renders itself through AVAudioUnitTimePitch.
    public static let localAudio = TempoLimits(minRate: 0.80, maxRate: 1.25)
    /// Apple Music through MusicKit's own `playbackRate`: tighter, because
    /// Pacer does not control the time-stretch quality.
    public static let streaming = TempoLimits(minRate: 0.88, maxRate: 1.14)
    /// Sources whose tempo cannot be touched.
    public static let fixed = TempoLimits(minRate: 1, maxRate: 1)

    public var allowsChange: Bool { maxRate > minRate }
}

/// The tempo at which to play one track for one target cadence.
public struct TempoPlan: Sendable, Equatable {
    /// Steps the runner takes per beat of the track (0.5, 1 or 2).
    public let multiplier: Double
    public let sourceBpm: Double
    public let rate: Double
    public let targetSpm: Double

    public var playbackBpm: Double { sourceBpm * rate }
    /// Cadence the listener can lock onto.
    public var perceivedSpm: Double { playbackBpm * multiplier }
    /// The limits still allow a real match (within 2 SPM).
    public var reachesTarget: Bool { abs(perceivedSpm - targetSpm) <= 2 }

    /// Best plan for a track of known tempo; nil when BPM is unknown/invalid.
    public static func make(targetSpm: Double, sourceBpm: Double?, limits: TempoLimits) -> TempoPlan? {
        guard let match = BpmMatcher.match(cadenceSpm: targetSpm, trackBpm: sourceBpm), let sourceBpm else {
            return nil
        }
        // Pick the multiplier by stretch (a ratio), not by SPM difference: a
        // half-time track 10 SPM away needs the same rate as a 1:1 one.
        let options = BpmMatchPreferences().multipliers.map { ($0, targetSpm / $0 / sourceBpm) }
        let best = options.min { a, b in cost(a) < cost(b) } ?? (match.multiplier, match.recommendedPlaybackRate)
        let rate = min(limits.maxRate, max(limits.minRate, best.1))
        return TempoPlan(multiplier: best.0, sourceBpm: sourceBpm, rate: rate, targetSpm: targetSpm)
    }

    private static func cost(_ option: (multiplier: Double, rate: Double)) -> Double {
        abs(log(option.rate)) + (option.multiplier == 1 ? 0 : 0.04)
    }
}
