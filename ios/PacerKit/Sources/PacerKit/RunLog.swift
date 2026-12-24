import Foundation

/// Diagnostic log: one CSV line per second, cadence reading or event, so a
/// real run can be analysed afterwards. Contains cadence, tempo and track
/// titles only: no location, no identifiers.
public struct RunLog: Sendable {
    public struct Row: Sendable {
        /// "reading" (sensor), "tick" (once a second) or "event".
        public var kind: String
        public var raw: Double?
        public var smoothed: Double?
        public var targetSpm: Int?
        public var musicSpm: Double?
        public var song: String?
        public var songBpm: Double?
        /// Playback rate Pacer asked for.
        public var requestedRate: Double?
        /// Playback rate the player claims.
        public var reportedRate: Double?
        /// Playback rate worked out from how fast the song position moves.
        public var measuredRate: Double?
        /// Seconds from the runner's change of pace to matching music.
        public var latency: Double?
        public var state: String
        /// Foreground or background, to find out what happens when locked.
        public var app: String
        public var event: String

        public init(
            kind: String = "event", raw: Double? = nil, smoothed: Double? = nil, targetSpm: Int? = nil,
            musicSpm: Double? = nil, song: String? = nil, songBpm: Double? = nil, requestedRate: Double? = nil,
            reportedRate: Double? = nil, measuredRate: Double? = nil, latency: Double? = nil,
            state: String = "", app: String = "", event: String = ""
        ) {
            self.kind = kind
            self.raw = raw
            self.smoothed = smoothed
            self.targetSpm = targetSpm
            self.musicSpm = musicSpm
            self.song = song
            self.songBpm = songBpm
            self.requestedRate = requestedRate
            self.reportedRate = reportedRate
            self.measuredRate = measuredRate
            self.latency = latency
            self.state = state
            self.app = app
            self.event = event
        }
    }

    public static let header = "seconds,kind,raw_spm,smoothed_spm,target_spm,music_spm,song,song_bpm,"
        + "requested_rate,reported_rate,measured_rate,adapt_latency_s,cadence_state,app_state,event"
    public let startedAt: Date
    public private(set) var lines: [String] = [RunLog.header]

    public init(startedAt: Date) { self.startedAt = startedAt }

    public mutating func append(_ row: Row, at t: Date) {
        func number(_ v: Double?, _ digits: Int = 1) -> String {
            v.map { String(format: "%.\(digits)f", $0) } ?? ""
        }
        func text(_ v: String) -> String {
            v.isEmpty ? "" : "\"" + v
                .replacingOccurrences(of: "\"", with: "\"\"")
                .replacingOccurrences(of: "\n", with: " ") + "\""
        }
        lines.append([
            number(t.timeIntervalSince(startedAt)), row.kind,
            number(row.raw), number(row.smoothed), row.targetSpm.map(String.init) ?? "", number(row.musicSpm),
            text(row.song ?? ""), number(row.songBpm), number(row.requestedRate, 3), number(row.reportedRate, 3),
            number(row.measuredRate, 3), number(row.latency), row.state, row.app, text(row.event),
        ].joined(separator: ","))
    }

    public var csv: String { lines.joined(separator: "\n") + "\n" }
}
