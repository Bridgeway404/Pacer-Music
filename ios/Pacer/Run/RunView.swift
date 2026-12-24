import SwiftUI
import PacerKit

/// The flagship Pacer screen: glanceable while running, dark, huge numbers.
/// Start / Pause / End stay pinned to the bottom in every state.
struct RunView: View {
    @Environment(RunCoordinator.self) private var coordinator
    @Environment(\.openURL) private var openURL
    @AppStorage("showDiagnostics") private var showDiagnostics = false
    @State private var showSummary = false
    @State private var showMusic = false
    @State private var confirmEnd = false

    var body: some View {
        @Bindable var coordinator = coordinator

        ZStack {
            Theme.backgroundGradient.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 18) {
                    header

                    if let notice = coordinator.notice {
                        NoticeCard(notice: notice) { act(on: notice) }
                    }

                    CadenceDial(
                        spm: coordinator.smoothedSpm,
                        pulse: coordinator.beatPulse,
                        isRunning: coordinator.runState == .running
                    )
                    .padding(.top, 4)

                    if coordinator.isActive { targetReadout }

                    ModeSwitcher(mode: $coordinator.mode)

                    if coordinator.mode == .paceMe {
                        TargetAdjuster(targetSpm: $coordinator.paceTargetSpm)
                    } else if !coordinator.isActive {
                        Text("Run naturally. The music finds your cadence and moves with you.")
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                            .multilineTextAlignment(.center)
                    }

                    if coordinator.isActive {
                        NowPlayingCard(
                            track: coordinator.currentTrack,
                            audibleSpm: coordinator.audibleSpm,
                            isPlaying: coordinator.isMusicPlaying
                        )
                        musicControls
                        if coordinator.providerKind == .tap { tapPad }
                        UpNextList(queue: coordinator.upNext)
                    } else {
                        musicSourceRow
                    }

                    if showDiagnostics {
                        DiagnosticsPanel(coordinator: coordinator)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
        }
        .safeAreaInset(edge: .bottom) {
            startStopControls
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Theme.background.opacity(0.92))
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showMusic) { MusicSetupView() }
        .sheet(isPresented: $showSummary) {
            if let summary = coordinator.lastSummary {
                SessionSummaryView(summary: summary, logURL: coordinator.lastLogURL)
                    .presentationDetents([.large])
            }
        }
    }

    private func act(on notice: RunNotice) {
        switch notice.action {
        case .openSettings:
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        case .chooseMusic:
            showMusic = true
        case nil:
            break
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("PACER")
                    .font(.system(size: 14, weight: .black, design: .rounded))
                    .tracking(5)
                    .foregroundStyle(Theme.accent)
                Text(formatDuration(coordinator.elapsed))
                    .font(.system(size: 26, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textPrimary)
                    .contentTransition(.numericText())
                    .accessibilityLabel("Run time \(formatDuration(coordinator.elapsed))")
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                SyncStatePill(state: coordinator.syncState)
                if coordinator.providerKind != .coreMotion {
                    // Never let made-up cadence pass for a real measurement.
                    Text(coordinator.providerKind == .simulator ? "SIMULATED CADENCE" : "TAPPED CADENCE")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .tracking(1)
                        .foregroundStyle(Theme.warn)
                }
            }
        }
        .padding(.top, 8)
    }

    private var targetReadout: some View {
        VStack(spacing: 6) {
            StatNumeral(
                value: coordinator.musicalTargetSpm.map(String.init) ?? "—",
                unit: coordinator.mode == .paceMe ? "YOUR TARGET" : "MUSIC TARGET",
                color: Theme.accentAlt,
                size: 40
            )
            if let gap = coordinator.paceGapSpm {
                Text(gapText(gap))
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(abs(gap) <= 4 ? Theme.accent : Theme.warn)
                    .contentTransition(.numericText())
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func gapText(_ gap: Int) -> String {
        if abs(gap) <= 2 { return "On pace" }
        return gap > 0 ? "Quicker steps: \(gap) to go" : "Ease off: \(-gap) over"
    }

    private var musicSourceRow: some View {
        Button { showMusic = true } label: {
            HStack(spacing: 14) {
                Image(systemName: "music.note.list")
                    .font(.title3.bold())
                    .foregroundStyle(Theme.accentAlt)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Music")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                    Text(musicTitle)
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Theme.textTertiary)
            }
            .pacerCard()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("musicSource")
        .accessibilityHint("Choose what plays during your run")
    }

    private var musicTitle: String {
        switch coordinator.musicSource {
        case .demo: "Pacer Beats"
        case .local: "My Music (\(coordinator.library.items.count) songs)"
        case .appleMusic: coordinator.applePlaylistName.map { "Apple Music: \($0)" } ?? "Apple Music"
        }
    }

    private var musicControls: some View {
        HStack(spacing: 14) {
            Button {
                coordinator.togglePlayback()
            } label: {
                Image(systemName: coordinator.isMusicPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 24, weight: .bold))
                    .frame(width: 68, height: 68)
                    .background(Theme.surfaceRaised, in: Circle())
                    .foregroundStyle(Theme.textPrimary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(coordinator.isMusicPlaying ? "Pause music" : "Play music")

            Button {
                coordinator.skip()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 22, weight: .bold))
                    .frame(width: 68, height: 68)
                    .background(Theme.surfaceRaised, in: Circle())
                    .foregroundStyle(Theme.textPrimary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Next song")
        }
        .disabled(coordinator.runState != .running)
        .opacity(coordinator.runState == .running ? 1 : 0.4)
    }

    private var tapPad: some View {
        Button {
            coordinator.tapProvider.registerTap()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: "hand.tap.fill")
                    .font(.system(size: 30, weight: .bold))
                Text("TAP EACH STEP")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .tracking(2)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 110)
            .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .foregroundStyle(Theme.accent)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.impact(weight: .medium), trigger: coordinator.rawSpm)
    }

    private var startStopControls: some View {
        HStack(spacing: 12) {
            switch coordinator.runState {
            case .idle, .ended:
                Button {
                    Task {
                        await coordinator.startRun()
                    }
                } label: {
                    Label("Start Run", systemImage: "figure.run")
                        .font(.system(size: 18, weight: .heavy, design: .rounded))
                        .frame(maxWidth: .infinity)
                        .frame(height: 62)
                        .background(Theme.accent, in: Capsule())
                        .foregroundStyle(.black)
                        .opacity(coordinator.isStarting ? 0.5 : 1)
                }
                .buttonStyle(.plain)
                .disabled(coordinator.isStarting)
            case .running, .paused:
                Button {
                    coordinator.togglePause()
                } label: {
                    Label(
                        coordinator.runState == .paused ? "Resume" : "Pause",
                        systemImage: coordinator.runState == .paused ? "play.fill" : "pause.fill"
                    )
                    .font(.system(size: 17, weight: .heavy, design: .rounded))
                    .frame(maxWidth: .infinity)
                    .frame(height: 62)
                    .background(Theme.surfaceRaised, in: Capsule())
                    .foregroundStyle(Theme.textPrimary)
                }
                .buttonStyle(.plain)

                Button {
                    confirmEnd = true
                } label: {
                    Label("End", systemImage: "stop.fill")
                        .font(.system(size: 17, weight: .heavy, design: .rounded))
                        .frame(maxWidth: .infinity)
                        .frame(height: 62)
                        .background(Theme.warn, in: Capsule())
                        .foregroundStyle(.black)
                }
                .buttonStyle(.plain)
                // One accidental tap must not end a run.
                .confirmationDialog("End this run?", isPresented: $confirmEnd, titleVisibility: .visible) {
                    Button("End Run", role: .destructive) {
                        Task {
                            await coordinator.endRun()
                            showSummary = coordinator.lastSummary != nil
                        }
                    }
                    Button("Keep Running", role: .cancel) {}
                }
            }
        }
    }
}

func formatDuration(_ seconds: TimeInterval) -> String {
    let total = max(0, Int(seconds))
    return total >= 3600
        ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
        : String(format: "%d:%02d", total / 60, total % 60)
}

/// A problem in plain words, with the button that fixes it.
struct NoticeCard: View {
    let notice: RunNotice
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(notice.text, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.warn)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let kind = notice.action {
                Button(kind == .openSettings ? "Open Settings" : "Choose Music", action: action)
                    .font(.subheadline.bold())
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.warn)
                    .foregroundStyle(.black)
            }
        }
        .pacerCard()
    }
}
