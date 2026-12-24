import Foundation

/// Field-test log: one CSV line per sample, tempo change or event, so a real
/// run can be analysed afterwards (adaptation latency, false stops, …).
/// Contains cadence and track titles only — no location, no identifiers.
public struct RunLog: Sendable {
    public struct Row: Sendable {
        public var raw: Double?
        public var smoothed: Double?
        public var targetSpm: Int?
        public var musicSpm: Double?
        public var state: String
        public var event: String

        public init(
            raw: Double? = nil, smoothed: Double? = nil, targetSpm: Int? = nil,
            musicSpm: Double? = nil, state: String = "", event: String = ""
        ) {
            self.raw = raw
            self.smoothed = smoothed
            self.targetSpm = targetSpm
            self.musicSpm = musicSpm
            self.state = state
            self.event = event
        }
    }

    public static let header = "seconds,raw_spm,smoothed_spm,target_spm,music_spm,state,event"
    public let startedAt: Date
    public private(set) var lines: [String] = [RunLog.header]

    public init(startedAt: Date) { self.startedAt = startedAt }

    public mutating func append(_ row: Row, at t: Date) {
        func number(_ v: Double?) -> String { v.map { String(format: "%.1f", $0) } ?? "" }
        let event = row.event.isEmpty ? "" : "\"" + row.event
            .replacingOccurrences(of: "\"", with: "\"\"")
            .replacingOccurrences(of: "\n", with: " ") + "\""
        lines.append([
            String(format: "%.1f", t.timeIntervalSince(startedAt)),
            number(row.raw), number(row.smoothed), row.targetSpm.map(String.init) ?? "",
            number(row.musicSpm), row.state, event,
        ].joined(separator: ","))
    }

    public var csv: String { lines.joined(separator: "\n") + "\n" }
}
