import Foundation
import PacerKit

/// Sources Pacer renders itself through AdaptiveAudioEngine — the full
/// adaptive-tempo experience.
@MainActor
class RenderedMusicProvider: MusicProviding {
    var id: MusicProviderID { fatalError("abstract") }
    var label: String { fatalError("abstract") }
    var capabilities: MusicProviderCapabilities { fatalError("abstract") }
    var onEvent: ((MusicEvent) -> Void)?

    private let engine: AdaptiveAudioEngine

    init(engine: AdaptiveAudioEngine) {
        self.engine = engine
    }

    var isAuthorized: Bool { true }
    func authorize() async throws {}
    func playlists() async throws -> [PacerPlaylist] { [] }
    func tracks(inPlaylist playlistID: String) async throws -> [PacerTrack] {
        try await playlists().first { $0.providerPlaylistID == playlistID }?.tracks ?? []
    }

    func source(for track: PacerTrack) throws -> AdaptiveAudioEngine.Source {
        throw MusicProviderError.notFound("No audio for \(track.name).")
    }

    func play(track: PacerTrack, rate: Double, upcoming: [PacerTrack]) async throws {
        engine.onEvent = { [weak self] event in
            switch event {
            case .trackEnding: self?.onEvent?(.trackEnding)
            case .interrupted: self?.onEvent?(.interrupted)
            case .interruptionEnded(let resume): self?.onEvent?(.interruptionEnded(shouldResume: resume))
            case .outputLost: self?.onEvent?(.outputLost)
            case .failed(let why): self?.onEvent?(.failed(why))
            }
        }
        try engine.play(source(for: track), rate: rate)
    }

    func setRate(_ rate: Double, ramp: TimeInterval) async { engine.setRate(rate, ramp: ramp) }
    func upcomingChanged(_ upcoming: [PacerTrack]) async {}
    func setDucked(_ ducked: Bool) { engine.setDucked(ducked) }
    func pause() async { engine.pause() }
    func resume() async throws { try engine.resume() }
    func stopPlayback() async { engine.stop() }
    func poll() {}
    var audibleRate: Double { engine.currentRate }
    var position: TimeInterval? { engine.isPlaying ? engine.position : nil }
}

/// Bundled, procedurally generated loops (scripts/generate-demo-audio.mjs).
/// Pacer authored the recordings, and their BPM is exact by construction.
final class DemoMusicProvider: RenderedMusicProvider {
    override var id: MusicProviderID { .demo }
    override var label: String { "Pacer Beats" }
    override var capabilities: MusicProviderCapabilities {
        MusicProviderCapabilities(
            limits: .localAudio,
            limitations: ["Built-in beats. Tempo follows you exactly."]
        )
    }

    static let demoTracks: [PacerTrack] = [
        (82, "Half-Time Roller"), (120, "Warmup Groove"), (140, "Steady State"), (150, "Cruise Control"),
        (160, "Tempo Runner"), (170, "Negative Split"), (180, "Kick Finish"),
    ].map { bpm, name in
        PacerTrack(
            id: "demo-\(bpm)", provider: .demo, providerTrackID: "demo-\(bpm)",
            name: name, artist: "Pacer Beats", bpm: Double(bpm), audioResource: "demo-\(bpm)"
        )
    }

    override func playlists() async throws -> [PacerPlaylist] {
        [PacerPlaylist(
            id: "demo-playlist", provider: .demo, providerPlaylistID: "demo-playlist",
            name: "Pacer Beats", tracks: Self.demoTracks
        )]
    }

    override func source(for track: PacerTrack) throws -> AdaptiveAudioEngine.Source {
        guard let name = track.audioResource,
              let url = Bundle.main.url(forResource: name, withExtension: "wav") else {
            throw MusicProviderError.notFound("Bundled audio for \(track.name) is missing.")
        }
        return .init(url: url, loops: true)
    }
}

/// The runner's own DRM-free music.
final class LocalMusicProvider: RenderedMusicProvider {
    override var id: MusicProviderID { .local }
    override var label: String { "My Music" }
    override var capabilities: MusicProviderCapabilities {
        MusicProviderCapabilities(
            limits: .localAudio,
            limitations: [
                "Your own DRM-free songs. Tempo follows you with pitch preserved.",
                "Downloads from Apple Music or Spotify are protected and cannot be added here.",
            ]
        )
    }

    private let library: LocalMusicLibrary

    init(engine: AdaptiveAudioEngine, library: LocalMusicLibrary) {
        self.library = library
        super.init(engine: engine)
    }

    override func playlists() async throws -> [PacerPlaylist] {
        [PacerPlaylist(
            id: "local-all", provider: .local, providerPlaylistID: "local-all",
            name: "My Music", tracks: library.tracks
        )]
    }

    override func source(for track: PacerTrack) throws -> AdaptiveAudioEngine.Source {
        guard let url = library.url(for: track.id) else {
            throw MusicProviderError.notFound("\(track.name) is no longer on this iPhone.")
        }
        return .init(url: url)
    }
}
