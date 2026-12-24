import Foundation
import PacerKit

/// Local persistence for runs done without an account (Demo Mode works with
/// zero sign-in). Summaries are stored as JSON in the app's Documents
/// directory and shown in History alongside cloud sessions.
struct LocalRunRecord: Codable, Identifiable {
    var id: UUID
    var startedAt: Date
    var endedAt: Date
    var mode: String
    var requestedTargetSpm: Int?
    var averageCadence: Double?
    var peakCadence: Double?
    var onBeatPercent: Double?
    var playlistName: String?
    var cadenceSource: String
    var samples: [SessionRecorder.SamplePoint]
    var songsPlayed: [SessionRecorder.SongPlay]
    var targetChanges: [SessionRecorder.TargetChange]

    /// Run time without pauses. Missing in records written by older builds.
    var activeDuration: TimeInterval?

    init(id: UUID = UUID(), summary: SessionRecorder.Summary, playlistName: String?) {
        self.id = id
        self.activeDuration = summary.activeDuration
        self.startedAt = summary.startedAt
        self.endedAt = summary.endedAt
        self.mode = summary.mode.rawValue
        self.requestedTargetSpm = summary.requestedTargetSpm
        self.averageCadence = summary.averageCadence
        self.peakCadence = summary.peakCadence
        self.onBeatPercent = summary.onBeatPercent
        self.playlistName = playlistName
        self.cadenceSource = summary.cadenceSource.rawValue
        self.samples = summary.samples
        self.songsPlayed = summary.songsPlayed
        self.targetChanges = summary.targetChanges
    }
}

enum LocalSessionStore {
    private static var directory: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("run-sessions", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func save(_ record: LocalRunRecord) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(record)
        let url = directory.appendingPathComponent("\(record.id.uuidString).json")
        try data.write(to: url, options: .atomic)
    }

    static func loadAll() -> [LocalRunRecord] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        )) ?? []
        return files
            .filter { $0.pathExtension == "json" }
            .compactMap { url in
                guard let data = try? Data(contentsOf: url) else { return nil }
                return try? decoder.decode(LocalRunRecord.self, from: data)
            }
            .sorted { $0.startedAt > $1.startedAt }
    }

    // MARK: Diagnostic logs (also visible in the Files app under Pacer)

    private static var logDirectory: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("run-logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmm"
        return formatter.string(from: date)
    }

    static func saveLog(_ csv: String, id: UUID, startedAt: Date) throws -> URL {
        let url = logDirectory.appendingPathComponent("pacer-run-\(stamp(startedAt))-\(id.uuidString.prefix(4)).csv")
        try write(csv, to: url)
        return url
    }

    static func saveReport(_ text: String) throws -> URL {
        let url = logDirectory.appendingPathComponent("pacer-tempo-check-\(stamp(Date())).txt")
        try write(text, to: url)
        return url
    }

    /// Readable and writable while the phone is locked: runs are saved then.
    private static func write(_ text: String, to url: URL) throws {
        try Data(text.utf8).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func logs() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: logDirectory, includingPropertiesForKeys: nil)) ?? [])
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    static func delete(id: UUID) {
        let url = directory.appendingPathComponent("\(id.uuidString).json")
        try? FileManager.default.removeItem(at: url)
    }
}
