import Foundation
import MediaPlayer
import MusicKit
import PacerKit

/// Apple Music via MusicKit.
///
/// Permitted and used here (see docs/INTEGRATIONS.md for sources):
///  - Authorization, library playlists, queue and playback control.
///  - `MusicPlayer.State.playbackRate`, a public settable property. Apple
///    withdrew it for subscription tracks in iOS 15.4 and restored it in
///    15.5; developers have reported it being ignored on later versions. So
///    every change is read back, and if the player does not comply Pacer
///    says so and falls back to choosing tracks by tempo.
///
/// Not available, and not worked around:
///  - The audio itself. No custom time-stretch, crossfade or ducking.
///  - BPM from the catalog. Tempo comes from the "BPM" field of songs in the
///    runner's library, or from tapping it in once.
///
/// Does not play in the iOS Simulator; needs a subscription and the MusicKit
/// app service enabled for the bundle ID.
@MainActor
final class AppleMusicProvider: MusicProviding {
    let id: MusicProviderID = .appleMusic
    let label = "Apple Music"
    let capabilities = MusicProviderCapabilities(
        limits: .streaming,
        limitations: [
            "Needs an Apple Music subscription.",
            "Songs need a BPM before Pacer can match them. Tap it in once per song.",
            "Tempo changes use Apple's own playback-speed control, within about ±13%.",
        ]
    )
    var onEvent: ((MusicEvent) -> Void)?

    /// MusicKit items keyed by PacerTrack id.
    private var libraryTracks: [String: Track] = [:]
    private var knownTracks: [String: PacerTrack] = [:]
    private var libraryPlaylists: [String: Playlist] = [:]
    private var taggedBpm: [String: Double]?

    private var current: PacerTrack?
    private var requestedRate: Double = 1
    private var rateMisses = 0
    private var rateTask: Task<Void, Never>?
    private var queuedNextID: String?
    /// What we last told the player to do, and when; polls ignore the
    /// player's transitional states right after a command.
    private var expectsPlaying = false
    private var lastCommandAt = Date.distantPast
    private var endReported = false

    private var player: ApplicationMusicPlayer { .shared }

    var isAuthorized: Bool { MusicAuthorization.currentStatus == .authorized }

    func authorize() async throws {
        guard await MusicAuthorization.request() == .authorized else {
            throw MusicProviderError.notAuthorized("Pacer needs access to Apple Music to play your playlists.")
        }
    }

    // MARK: Library

    func playlists() async throws -> [PacerPlaylist] {
        if !isAuthorized { try await authorize() }
        var request = MusicLibraryRequest<Playlist>()
        request.limit = 100
        let response = try await request.response()
        return response.items.map { playlist in
            let pid = playlist.id.rawValue
            libraryPlaylists[pid] = playlist
            return PacerPlaylist(
                id: "apple:\(pid)", provider: .appleMusic, providerPlaylistID: pid, name: playlist.name,
                artworkURL: playlist.artwork?.url(width: 300, height: 300)
            )
        }
    }

    func tracks(inPlaylist playlistID: String) async throws -> [PacerTrack] {
        if libraryPlaylists[playlistID] == nil { _ = try await playlists() }
        guard let playlist = libraryPlaylists[playlistID] else {
            throw MusicProviderError.notFound("That playlist is no longer in your library.")
        }
        let detailed = try await playlist.with([.tracks])
        let tagged = await loadTaggedBpm()
        var result: [PacerTrack] = []
        for track in detailed.tracks ?? [] {
            let tid = "apple:\(track.id.rawValue)"
            libraryTracks[tid] = track
            let pacerTrack = PacerTrack(
                id: tid, provider: .appleMusic, providerTrackID: track.id.rawValue,
                name: track.title, artist: track.artistName,
                artworkURL: track.artwork?.url(width: 300, height: 300),
                durationMs: track.duration.map { Int($0 * 1000) },
                bpm: BpmStore.shared[tid] ?? tagged[Self.key(track.title, track.artistName)]
            )
            knownTracks[tid] = pacerTrack
            result.append(pacerTrack)
        }
        return result
    }

    /// BPM values already present in the runner's media library.
    private func loadTaggedBpm() async -> [String: Double] {
        if let taggedBpm { return taggedBpm }
        let found = await Task.detached(priority: .userInitiated) {
            var result: [String: Double] = [:]
            for item in MPMediaQuery.songs().items ?? [] where item.beatsPerMinute > 0 {
                result[Self.key(item.title ?? "", item.artist ?? "")] = Double(item.beatsPerMinute)
            }
            return result
        }.value
        taggedBpm = found
        return found
    }

    nonisolated private static func key(_ title: String, _ artist: String) -> String {
        "\(title.lowercased())|\(artist.lowercased())"
    }

    // MARK: Playback

    func play(track: PacerTrack, rate: Double, upcoming: [PacerTrack]) async throws {
        guard let musicTrack = libraryTracks[track.id] else {
            throw MusicProviderError.notFound("\(track.name) is not in the loaded playlist.")
        }
        rateTask?.cancel()
        noteCommand(playing: true)
        let queue = [musicTrack] + upcoming.compactMap { libraryTracks[$0.id] }
        player.queue = ApplicationMusicPlayer.Queue(for: queue)
        queuedNextID = upcoming.first?.id
        current = track
        endReported = false
        requestedRate = rate
        rateMisses = 0
        // Apple: play() resets the rate to 1, so set it on both sides.
        try await player.prepareToPlay()
        player.state.playbackRate = Float(rate)
        try await player.play()
        player.state.playbackRate = Float(rate)
        noteCommand(playing: true)
    }

    func setRate(_ rate: Double, ramp: TimeInterval) async {
        rateTask?.cancel()
        let from = requestedRate
        requestedRate = rate
        rateMisses = 0
        let steps = max(1, Int(ramp / 0.5))
        rateTask = Task {
            for step in 1...steps {
                guard !Task.isCancelled else { return }
                player.state.playbackRate = Float(from + (rate - from) * Double(step) / Double(steps))
                if step < steps { try? await Task.sleep(for: .milliseconds(500)) }
            }
        }
        lastCommandAt = Date().addingTimeInterval(ramp)
    }

    func upcomingChanged(_ upcoming: [PacerTrack]) async {
        guard let next = upcoming.first, next.id != queuedNextID, let track = libraryTracks[next.id] else { return }
        queuedNextID = next.id
        try? await player.queue.insert(track, position: .afterCurrentEntry)
    }

    /// MusicKit offers no volume control; the music simply keeps playing.
    func setDucked(_ ducked: Bool) {}

    func pause() async {
        noteCommand(playing: false)
        player.pause()
    }

    func resume() async throws {
        noteCommand(playing: true)
        try await player.play()
        player.state.playbackRate = Float(requestedRate)
        noteCommand(playing: true)
    }

    func stopPlayback() async {
        rateTask?.cancel()
        noteCommand(playing: false)
        player.stop()
        current = nil
        queuedNextID = nil
    }

    var audibleRate: Double {
        let rate = Double(player.state.playbackRate)
        return rate > 0 ? rate : 1
    }

    private func noteCommand(playing: Bool) {
        expectsPlaying = playing
        lastCommandAt = Date()
    }

    func poll() {
        guard current != nil, Date().timeIntervalSince(lastCommandAt) > 2.5 else { return }
        detectAdvance()
        switch player.state.playbackStatus {
        case .playing:
            if !expectsPlaying {
                expectsPlaying = true
                onEvent?(.resumedExternally)
            }
            verifyRate()
        case .interrupted:
            if expectsPlaying {
                expectsPlaying = false
                onEvent?(.interrupted)
            }
        case .stopped:
            if expectsPlaying, !endReported {
                endReported = true
                onEvent?(.trackEnding)
            }
        case .paused:
            if expectsPlaying {
                expectsPlaying = false
                onEvent?(.pausedExternally)
            }
        default:
            break
        }
    }

    private func detectAdvance() {
        guard let entry = player.queue.currentEntry, let current, entry.title != current.name else { return }
        let match = knownTracks.values.first {
            $0.name == entry.title && (entry.subtitle.map { s in s.contains($0.artist) } ?? true)
        } ?? knownTracks.values.first { $0.name == entry.title }
        guard let match, match.id != current.id else { return }
        self.current = match
        queuedNextID = nil
        onEvent?(.advanced(match))
    }

    private func verifyRate() {
        guard abs(Double(player.state.playbackRate) - requestedRate) > 0.02 else {
            rateMisses = 0
            return
        }
        rateMisses += 1
        if rateMisses <= 3 {
            player.state.playbackRate = Float(requestedRate)
        } else {
            requestedRate = Double(player.state.playbackRate)
            rateMisses = 0
            onEvent?(.tempoControlLost)
        }
    }
}
