import MediaPlayer
import PacerKit
import SwiftUI
import UniformTypeIdentifiers

/// Choose the music for the run, add songs, and fix their BPM.
struct MusicSetupView: View {
    @Environment(RunCoordinator.self) private var coordinator
    @Environment(\.dismiss) private var dismiss

    @State private var playlists: [PacerPlaylist] = []
    @State private var tracks: [PacerTrack] = []
    @State private var isLoading = false
    @State private var error: String?
    @State private var pickingFiles = false
    @State private var pickingSongs = false
    @State private var editing: PacerTrack?

    var body: some View {
        @Bindable var coordinator = coordinator
        NavigationStack {
            List {
                Section {
                    Picker("Source", selection: $coordinator.musicSource) {
                        ForEach(MusicSourceKind.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets())
                    .disabled(coordinator.isActive || coordinator.tempoCheck.isRunning)
                } footer: {
                    if coordinator.isActive { Text("End this run to change the music source.") }
                }
                .listRowBackground(Color.clear)

                switch coordinator.musicSource {
                case .demo: demoSection
                case .local: localSections
                case .appleMusic: appleSections
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.backgroundGradient.ignoresSafeArea())
            .navigationTitle("Music")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task(id: coordinator.musicSource) { await reload() }
            .fileImporter(isPresented: $pickingFiles, allowedContentTypes: [.audio], allowsMultipleSelection: true) {
                if case .success(let urls) = $0 { Task { await coordinator.library.importFiles(urls) } }
            }
            .sheet(isPresented: $pickingSongs) {
                SongPicker { songs in Task { await coordinator.library.addLibrarySongs(songs) } }
                    .ignoresSafeArea()
            }
            .sheet(item: $editing) { track in
                BpmEditor(track: track, canPlay: !coordinator.isActive) { bpm in
                    coordinator.setBpm(bpm, for: track)
                    tracks = tracks.map { $0.id == track.id ? $0.with(bpm: bpm) : $0 }
                }
                .presentationDetents([.medium, .large])
            }
        }
        .preferredColorScheme(.dark)
    }

    private var demoSection: some View {
        Section {
            ForEach(DemoMusicProvider.demoTracks) { row($0, editable: false) }
        } footer: {
            Text("Built-in beats whose tempo follows you exactly. The quickest way to feel what Pacer does.")
        }
        .listRowBackground(Theme.surface)
    }

    @ViewBuilder
    private var localSections: some View {
        let library = coordinator.library
        Section {
            Button { pickingFiles = true } label: { Label("Add audio files", systemImage: "folder.badge.plus") }
            Button { pickingSongs = true } label: {
                Label("Add songs bought on iTunes", systemImage: "music.note.list")
            }
            if let progress = library.progress {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(progress).foregroundStyle(Theme.textSecondary)
                }
            }
            if let problem = library.problem {
                Text(problem).font(.footnote).foregroundStyle(Theme.warn)
            }
        } footer: {
            Text("Works with songs you own that have no copy protection: MP3, M4A, WAV, AIFF, FLAC. Pacer measures each song's BPM on your iPhone.")
        }
        .listRowBackground(Theme.surface)

        if !library.items.isEmpty {
            Section("Songs") {
                ForEach(library.tracks) { track in
                    row(track, editable: true, uncertain: library.items.first { $0.id == track.id }?.needsReview ?? false)
                }
                .onDelete { offsets in
                    offsets.map { library.items[$0].id }.forEach(library.remove)
                }
                .deleteDisabled(coordinator.isActive)
            }
            .listRowBackground(Theme.surface)
        }
    }

    @ViewBuilder
    private var appleSections: some View {
        Section {
            if isLoading { ProgressView() }
            if let error {
                Text(error).font(.footnote).foregroundStyle(Theme.warn)
                Button("Try Again") { Task { await reload() } }
            }
            ForEach(playlists) { playlist in
                Button {
                    coordinator.selectApplePlaylist(playlist)
                    Task { await loadTracks() }
                } label: {
                    HStack {
                        Text(playlist.name).foregroundStyle(Theme.textPrimary)
                        Spacer()
                        if playlist.providerPlaylistID == coordinator.applePlaylistID {
                            Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                        }
                    }
                }
                .disabled(coordinator.isActive)
            }
        } header: {
            Text("Playlist")
        } footer: {
            Text("Apple does not share song tempos. Pacer uses BPM values already in your library; tap a song below to add a missing one.")
        }
        .listRowBackground(Theme.surface)

        if !tracks.isEmpty {
            let known = tracks.filter { $0.bpm != nil }.count
            if !coordinator.isActive { tempoCheckSection }
            Section("\(known) of \(tracks.count) songs have a BPM") {
                ForEach(tracks) { row($0, editable: true) }
            }
            .listRowBackground(Theme.surface)
        }
    }

    /// One minute that settles what Apple Music can do on this iPhone.
    private var tempoCheckSection: some View {
        let check = coordinator.tempoCheck
        return Section {
            Button {
                guard let track = tracks.first(where: { $0.bpm != nil }) ?? tracks.first else { return }
                Task { await coordinator.checkAppleTempo(with: track) }
            } label: {
                HStack {
                    Text(check.isRunning ? check.stage : "Check tempo control (40 seconds)")
                    Spacer()
                    if check.isRunning { ProgressView() }
                }
            }
            .disabled(check.isRunning)
            ForEach(check.steps) { step in
                HStack {
                    Text("Asked for \(TempoCheck.percent(step.requested))")
                    Spacer()
                    Text(step.measured.map { "played at \(TempoCheck.percent($0))" } ?? "not measurable")
                        .foregroundStyle(step.obeyed ? Theme.accent : Theme.warn)
                }
                .font(.footnote)
                .monospacedDigit()
            }
            if let verdict = check.verdict { Text(verdict).font(.footnote.bold()) }
            if let url = check.reportURL { ShareLink("Share result", item: url) }
        } header: {
            Text("Does the tempo really change?")
        } footer: {
            Text("Plays a song at normal, faster and slower speed and measures what really happens. Until it passes, Pacer plays Apple Music at normal speed and matches you by choosing songs.")
        }
        .listRowBackground(Theme.surface)
    }

    private func row(_ track: PacerTrack, editable: Bool, uncertain: Bool = false) -> some View {
        Button { if editable { editing = track } } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.name).foregroundStyle(Theme.textPrimary).lineLimit(1)
                    if !track.artist.isEmpty {
                        Text(track.artist).font(.footnote).foregroundStyle(Theme.textSecondary).lineLimit(1)
                    }
                }
                Spacer()
                if let bpm = track.bpm {
                    Text("\(Int(bpm.rounded())) BPM\(uncertain ? "?" : "")")
                        .monospacedDigit()
                        .foregroundStyle(uncertain ? Theme.warn : Theme.textSecondary)
                } else {
                    Text("Set BPM").foregroundStyle(Theme.accentAlt)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func reload() async {
        error = nil
        tracks = []
        playlists = []
        guard coordinator.musicSource == .appleMusic else { return }
        isLoading = true
        do {
            playlists = try await coordinator.activeMusicProvider.playlists()
            if playlists.isEmpty { error = "No playlists found in your Apple Music library." }
        } catch {
            self.error = error.localizedDescription
        }
        isLoading = false
        await loadTracks()
    }

    private func loadTracks() async {
        guard let id = coordinator.applePlaylistID, coordinator.musicSource == .appleMusic,
              playlists.contains(where: { $0.providerPlaylistID == id }) else { return }
        do {
            tracks = try await coordinator.activeMusicProvider.tracks(inPlaylist: id)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Tap along with a song to set its BPM, or correct the estimate.
struct BpmEditor: View {
    let track: PacerTrack
    /// The song can be played here to tap along with (not during a run).
    let canPlay: Bool
    let onSave: (Double) -> Void

    @Environment(RunCoordinator.self) private var coordinator
    @State private var isPlaying = false
    @State private var problem: String?

    @Environment(\.dismiss) private var dismiss
    @State private var bpm: Double
    @State private var tapper = TapCadenceCalculator(windowTaps: 16, idleTimeout: 3)
    @State private var taps = 0

    init(track: PacerTrack, canPlay: Bool, onSave: @escaping (Double) -> Void) {
        self.track = track
        self.canPlay = canPlay
        self.onSave = onSave
        _bpm = State(initialValue: track.bpm ?? 120)
    }

    var body: some View {
        VStack(spacing: 18) {
            Text(track.name).font(.headline).lineLimit(1)
            if canPlay {
                Button(isPlaying ? "Stop song" : "Play song", systemImage: isPlaying ? "stop.fill" : "play.fill") {
                    let start = !isPlaying
                    isPlaying = start
                    Task {
                        do {
                            if start { try await coordinator.preview(track) } else { await coordinator.stopPreview() }
                        } catch {
                            isPlaying = false
                            problem = error.localizedDescription
                        }
                    }
                }
                .buttonStyle(.bordered)
            }
            if let problem { Text(problem).font(.footnote).foregroundStyle(Theme.warn) }
            Text("\(Int(bpm.rounded())) BPM")
                .pacerFont(48, .heavy)
                .monospacedDigit()
                .foregroundStyle(Theme.accent)
            Button {
                let now = Date()
                if tapper.isIdle(now: now) { tapper.reset() }
                tapper.tap(at: now)
                taps += 1
                if let value = tapper.currentSpm(now: now), (40...240).contains(value) { bpm = value }
            } label: {
                Text("Tap to the beat")
                    .font(.title3.bold())
                    .frame(maxWidth: .infinity, minHeight: 96)
                    .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 20))
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.impact, trigger: taps)
            HStack {
                Button("Half") { bpm = max(40, bpm / 2) }
                Button("−1") { bpm = max(40, bpm.rounded() - 1) }
                Button("+1") { bpm = min(240, bpm.rounded() + 1) }
                Button("Double") { bpm = min(240, bpm * 2) }
            }
            .buttonStyle(.bordered)
            Button {
                onSave(bpm)
                dismiss()
            } label: {
                Text("Save").bold().frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(.black)
            .tint(Theme.accent)
        }
        .padding(24)
        .foregroundStyle(Theme.textPrimary)
        .frame(maxHeight: .infinity)
        .background(Theme.background)
        .onDisappear { if isPlaying { Task { await coordinator.stopPreview() } } }
        .preferredColorScheme(.dark)
    }
}

/// System picker limited to songs stored on the phone without DRM.
struct SongPicker: UIViewControllerRepresentable {
    let onPick: ([MPMediaItem]) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> MPMediaPickerController {
        let picker = MPMediaPickerController(mediaTypes: .music)
        picker.allowsPickingMultipleItems = true
        picker.showsCloudItems = false
        picker.showsItemsWithProtectedAssets = false
        picker.prompt = "Songs you own, stored on this iPhone"
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: MPMediaPickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, MPMediaPickerControllerDelegate {
        private let parent: SongPicker
        init(_ parent: SongPicker) { self.parent = parent }

        func mediaPicker(_ picker: MPMediaPickerController, didPickMediaItems items: MPMediaItemCollection) {
            parent.onPick(items.items)
            parent.dismiss()
        }

        func mediaPickerDidCancel(_ picker: MPMediaPickerController) { parent.dismiss() }
    }
}
