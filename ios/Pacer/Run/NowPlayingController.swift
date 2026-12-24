import MediaPlayer
import PacerKit

/// Lock screen, Control Center and headphone buttons for audio Pacer renders
/// itself. (Apple Music publishes its own Now Playing information.)
@MainActor
final class NowPlayingController {
    private weak var coordinator: RunCoordinator?
    private var tokens: [(MPRemoteCommand, Any)] = []

    init(coordinator: RunCoordinator) {
        self.coordinator = coordinator
    }

    func activate() {
        guard tokens.isEmpty, coordinator?.musicSource != .appleMusic else { return }
        let center = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor (RunCoordinator) -> Void) {
            command.isEnabled = true
            tokens.append((command, command.addTarget { [weak self] _ in
                Task { @MainActor in if let c = self?.coordinator { action(c) } }
                return .success
            }))
        }
        on(center.playCommand) { if !$0.isMusicPlaying { $0.togglePlayback() } }
        on(center.pauseCommand) { if $0.isMusicPlaying { $0.togglePlayback() } }
        on(center.togglePlayPauseCommand) { $0.togglePlayback() }
        on(center.nextTrackCommand) { $0.skip() }
    }

    func deactivate() {
        tokens.forEach { $0.0.removeTarget($0.1) }
        tokens = []
        if coordinator?.musicSource != .appleMusic {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        }
    }

    func update() {
        guard !tokens.isEmpty, let coordinator, let track = coordinator.currentTrack else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: track.name,
            MPMediaItemPropertyArtist: track.artist,
            MPNowPlayingInfoPropertyIsLiveStream: true,
            MPNowPlayingInfoPropertyPlaybackRate: coordinator.isMusicPlaying ? 1.0 : 0.0,
        ]
    }
}
