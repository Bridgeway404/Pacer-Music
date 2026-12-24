import Foundation
import MediaPlayer
import MusicKit
import PacerKit
import UIKit

/// Apple Music via MusicKit (sources in docs/INTEGRATIONS.md).
///
///  - Library playlists, queue and playback control work as documented.
///  - `MusicPlayer.State.playbackRate` is public and settable, and Apple said
///    in 2022 that it applies to subscription songs. Developers report that
///    iOS 17 ignores it in the background while still reporting the requested
///    value, and that iOS 26.0 breaks playback when it is used. Pacer
///    therefore leaves the rate alone until TempoCheck has measured, on this
///    iPhone and iOS version, that it works.
///  - Pacer never touches the audio: no time-stretch, crossfade or ducking.
///  - Apple shares no BPM. It comes from the "BPM" field of library songs or
///    from the runner tapping it in.
///
/// Does not play in the iOS Simulator.
@MainActor
final class AppleMusicProvider: MusicProviding {
    let id: MusicProviderID = .appleMusic
    let label = "Apple Music"
    var capabilities: MusicProviderCapabilities {
        MusicProviderCapabilities(
            limits: Self.tempoVerified ? .streaming : .fixed,
            limitations: [
                "Needs an Apple Music subscription.",
                "Songs need a BPM before Pacer can match them. Tap it in once per song.",
                Self.tempoVerified
                    ? "The tempo check passed on this iPhone: Pacer adjusts speed by up to about 13%."
                    : "Pacer picks songs near your cadence and plays them at normal speed. Run the tempo check under Music to find out whether this iPhone allows more.",
            ]
        )
    }

    /// Set by TempoCheck. Tied to the iOS version, because Apple has broken
    /// and repaired this control between releases.
    static var tempoVerified: Bool {
        get { UserDefaults.standard.string(forKey: "appleTempoVerified") == UIDevice.current.systemVersion }
        set { UserDefaults.standard.set(newValue ? UIDevice.current.systemVersion : nil, forKey: "appleTempoVerified") }
    }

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
    private var monitor = StreamingPlayerMonitor()
    private var playGeneration = 0
    var onLog: ((String) -> Void)?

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
        var items = try await request.response().items
        while items.hasNextBatch, let next = try await items.nextBatch() { items += next }
        return items.map { playlist in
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
        var tracks = detailed.tracks ?? []
        while tracks.hasNextBatch, let next = try await tracks.nextBatch() { tracks += next }
        for track in tracks {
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
        playGeneration += 1
        let generation = playGeneration
        monitor.beginLoading()
        defer {
            if generation == playGeneration { monitor.commanded(playing: monitor.expectsPlaying, at: Date()) }
        }
        let queue = [musicTrack] + upcoming.compactMap { libraryTracks[$0.id] }
        player.queue = ApplicationMusicPlayer.Queue(for: queue)
        queuedNextID = upcoming.first?.id
        current = track
        requestedRate = rate
        rateMisses = 0
        do {
            try await player.prepareToPlay()
            try await player.play()
        } catch {
            monitor.commanded(playing: false, at: Date())
            throw error
        }
        // play() resets the rate to 1, so it can only be set afterwards.
        push(rate: rate)
    }

    /// Leave the player's rate control alone unless there is something to
    /// change: on some iOS versions merely using it disturbs playback.
    private func push(rate: Double) {
        if abs(Double(player.state.playbackRate) - rate) > 0.005 { player.state.playbackRate = Float(rate) }
    }

    func setRate(_ rate: Double, ramp: TimeInterval) async {
        rateTask?.cancel()
        let from = requestedRate
        requestedRate = rate
        rateMisses = 0
        // Setting a rate can start a paused player; resume() applies it.
        guard monitor.expectsPlaying else { return }
        let steps = max(1, Int(ramp / 0.5))
        rateTask = Task {
            for step in 1...steps {
                guard !Task.isCancelled, monitor.expectsPlaying else { return }
                push(rate: from + (rate - from) * Double(step) / Double(steps))
                if step < steps { try? await Task.sleep(for: .milliseconds(500)) }
            }
        }
        monitor.commanded(playing: true, at: Date(), settle: ramp + 2.5)
    }

    func upcomingChanged(_ upcoming: [PacerTrack]) async {
        guard current != nil, let next = upcoming.first, next.id != queuedNextID,
              let track = libraryTracks[next.id] else { return }
        do {
            try await player.queue.insert(track, position: .afterCurrentEntry)
            queuedNextID = next.id
        } catch {
            onLog?("error: could not queue \(next.name): \(error.localizedDescription)")
        }
    }

    /// MusicKit offers no volume control; the music simply keeps playing.
    func setDucked(_ ducked: Bool) {}

    func pause() async {
        rateTask?.cancel()
        monitor.commanded(playing: false, at: Date())
        player.pause()
    }

    func resume() async throws {
        monitor.beginLoading()
        do {
            try await player.play()
        } catch {
            monitor.commanded(playing: false, at: Date())
            throw error
        }
        monitor.commanded(playing: true, at: Date())
        push(rate: requestedRate)
    }

    func stopPlayback() async {
        rateTask?.cancel()
        playGeneration += 1
        monitor.commanded(playing: false, at: Date())
        if current != nil { player.stop() }
        current = nil
        queuedNextID = nil
    }

    var audibleRate: Double {
        let rate = Double(player.state.playbackRate)
        return rate > 0 ? rate : 1
    }

    var position: TimeInterval? {
        current != nil && player.state.playbackStatus == .playing ? player.playbackTime : nil
    }

    func poll() {
        let now = Date()
        guard current != nil, monitor.isSettled(at: now) else { return }
        detectAdvance()
        let status: StreamingPlayerMonitor.Status = switch player.state.playbackStatus {
        case .playing: .playing
        case .paused: .paused
        case .stopped: .stopped
        case .interrupted: .interrupted
        default: .other
        }
        switch monitor.observe(status, position: player.playbackTime, at: now) {
        case .pausedExternally:
            rateTask?.cancel()
            onEvent?(.pausedExternally)
        case .interrupted:
            rateTask?.cancel()
            onEvent?(.interrupted)
        case .resumedExternally: onEvent?(.resumedExternally)
        case .ended: onEvent?(.trackEnding)
        case nil: if status == .playing { verifyRate() }
        }
    }

    private func detectAdvance() {
        guard let entry = player.queue.currentEntry, let current, entry.title != current.name else { return }
        let sameTitle = knownTracks.values.filter { $0.name == entry.title }
        let match = sameTitle.first { entry.subtitle?.contains($0.artist) == true } ?? sameTitle.first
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
            requestedRate = 1
            rateMisses = 0
            onEvent?(.tempoControlLost)
        }
    }
}
