import Foundation
import PacerKit

/// Abstraction over music sources (demo beats, the runner's own files,
/// Apple Music, later Spotify).
///
/// Provider-specific restrictions stay inside a provider implementation and
/// never leak into the cadence engine or MusicDirector. What a source is
/// allowed to do is declared explicitly so the UI can be honest about it.
struct MusicProviderCapabilities: Sendable {
    /// How far the tempo may be changed; `.fixed` when it may not.
    let limits: TempoLimits
    /// Honest notes about what limits apply (shown in Settings).
    let limitations: [String]
}

/// Things a player does that Pacer did not ask for.
enum MusicEvent {
    case trackEnding
    /// A streaming queue moved on by itself.
    case advanced(PacerTrack)
    case interrupted
    case interruptionEnded(shouldResume: Bool)
    case outputLost
    /// Play/pause from the lock screen, Control Center or headphones.
    case pausedExternally
    case resumedExternally
    /// The player ignored the requested tempo.
    case tempoControlLost
    case failed(String)
}

@MainActor
protocol MusicProviding: AnyObject {
    var id: MusicProviderID { get }
    var label: String { get }
    var capabilities: MusicProviderCapabilities { get }
    var onEvent: ((MusicEvent) -> Void)? { get set }

    /// Request whatever authorization the provider needs. Throws on denial.
    func authorize() async throws
    var isAuthorized: Bool { get }

    func playlists() async throws -> [PacerPlaylist]
    func tracks(inPlaylist playlistID: String) async throws -> [PacerTrack]

    /// `upcoming` lets a streaming player continue even if iOS suspends us.
    func play(track: PacerTrack, rate: Double, upcoming: [PacerTrack]) async throws
    func setRate(_ rate: Double, ramp: TimeInterval) async
    func upcomingChanged(_ upcoming: [PacerTrack]) async
    func setDucked(_ ducked: Bool)
    func pause() async
    func resume() async throws
    func stopPlayback() async
    /// Called once a second while a run is active.
    func poll()
    /// Tempo multiplier the player reports right now.
    var audibleRate: Double { get }
    /// Seconds into the current song; nil when nothing is loaded.
    var position: TimeInterval? { get }
}

enum MusicProviderError: LocalizedError {
    case notAuthorized(String)
    case unavailable(String)
    case notFound(String)

    var errorDescription: String? {
        switch self {
        case .notAuthorized(let why), .unavailable(let why), .notFound(let why): why
        }
    }

    var needsSettings: Bool {
        if case .notAuthorized = self { return true }
        return false
    }
}

/// BPM values the runner entered or confirmed, keyed by PacerTrack id. They
/// outrank every other source.
@MainActor
final class BpmStore {
    static let shared = BpmStore()
    private let key = "bpmOverrides"
    private var values: [String: Double]

    private init() {
        values = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
    }

    subscript(id: String) -> Double? {
        get { values[id] }
        set {
            values[id] = newValue
            UserDefaults.standard.set(values, forKey: key)
        }
    }
}
