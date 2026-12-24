import Foundation

/// Interprets a streaming player that Pacer only observes once a second.
///
/// Such a player passes through "paused" and "stopped" while it loads, and
/// reports the end of its queue as either. Taking those at face value would
/// record a pause the runner never asked for and end all adaptation.
public struct StreamingPlayerMonitor: Sendable {
    public enum Status: Sendable, Equatable { case playing, paused, stopped, interrupted, other }
    public enum Event: Sendable, Equatable { case pausedExternally, resumedExternally, interrupted, ended }

    public private(set) var expectsPlaying = false
    private var isLoading = false
    private var settledAt = Date.distantPast
    private var last: Status?
    private var endReported = false

    public init() {}

    /// Pacer is about to load and start a song, which can take many seconds.
    public mutating func beginLoading() {
        isLoading = true
        expectsPlaying = true
        endReported = false
        last = nil
    }

    /// Loading ended, or another command was given. Reports are ignored for
    /// `settle` seconds while the player catches up.
    public mutating func commanded(playing: Bool, at now: Date, settle: TimeInterval = 2.5) {
        isLoading = false
        expectsPlaying = playing
        if playing { endReported = false }
        settledAt = now.addingTimeInterval(settle)
        last = nil
    }

    public func isSettled(at now: Date) -> Bool { !isLoading && now >= settledAt }

    /// An event is raised only when two polls in a row agree.
    public mutating func observe(_ status: Status, position: TimeInterval, at now: Date) -> Event? {
        guard isSettled(at: now) else { return nil }
        defer { last = status }
        guard status == last else { return nil }
        switch status {
        case .playing:
            guard !expectsPlaying else { return nil }
            expectsPlaying = true
            return .resumedExternally
        case .interrupted:
            guard expectsPlaying else { return nil }
            expectsPlaying = false
            return .interrupted
        case .stopped:
            return end()
        case .paused:
            // A queue that ran out rests at the start of a song.
            if position < 0.5 { return end() }
            guard expectsPlaying else { return nil }
            expectsPlaying = false
            return .pausedExternally
        case .other:
            return nil
        }
    }

    private mutating func end() -> Event? {
        guard expectsPlaying, !endReported else { return nil }
        endReported = true
        return .ended
    }
}
