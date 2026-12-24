import SwiftUI
import PacerKit

/// Subtle beat visualization: a ring that breathes on every beat.
struct BeatPulseRing: View {
    let pulse: Int
    let isActive: Bool

    @State private var animate = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle()
            .stroke(Theme.accent.opacity(isActive ? 0.55 : 0.15), lineWidth: 3)
            .scaleEffect(animate ? 1.0 : 0.88)
            .opacity(animate ? 0.25 : 0.9)
            .animation(.easeOut(duration: 0.5), value: animate)
            .onChange(of: pulse) {
                guard !reduceMotion else { return }
                animate = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    animate = false
                }
            }
    }
}

/// The big cadence dial: current SPM inside a pulsing ring.
struct CadenceDial: View {
    let spm: Double?
    let pulse: Int
    let isRunning: Bool

    var body: some View {
        ZStack {
            Circle()
                .stroke(Theme.surfaceRaised, lineWidth: 3)
            BeatPulseRing(pulse: pulse, isActive: isRunning)
            VStack(spacing: 2) {
                Text(spm.map { String(Int($0.rounded())) } ?? "—")
                    .pacerFont(88, .black)
                    .monospacedDigit()
                    .foregroundStyle(Theme.textPrimary)
                    .contentTransition(.numericText())
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                Text("SPM")
                    .pacerFont(15, .bold)
                    .tracking(4)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .frame(width: 230, height: 230)
        .animation(.snappy, value: spm != nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spm.map { "Cadence \(Int($0.rounded())) steps per minute" } ?? "Cadence not detected yet")
    }
}

/// Music sync status pill (matching / catching up / …).
struct SyncStatePill: View {
    let state: MusicSyncState

    private var color: Color {
        switch state {
        case .matching: Theme.accent
        case .speedingUp, .slowingDown: Theme.warn
        case .finding, .natural: Theme.accentAlt
        case .ready, .standing, .paused: Theme.textTertiary
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(state.rawValue)
                .pacerFont(13, .semibold)
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Theme.surface, in: Capsule())
    }
}

/// Follow Me / Pace Me switcher with large touch targets.
struct ModeSwitcher: View {
    @Binding var mode: RunMode

    var body: some View {
        HStack(spacing: 0) {
            ForEach(RunMode.allCases) { candidate in
                Button {
                    withAnimation(.snappy) { mode = candidate }
                } label: {
                    Text(candidate.displayName)
                        .pacerFont(15, .bold)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        // Without this only the letters of the unselected
                        // mode can be tapped, not the area around them.
                        .contentShape(Capsule())
                        .background(
                            mode == candidate ? Theme.surfaceRaised : .clear,
                            in: Capsule()
                        )
                        .foregroundStyle(mode == candidate ? Theme.textPrimary : Theme.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(mode == candidate ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Theme.surface, in: Capsule())
    }
}

/// Pace Me target adjuster: quick presets + fine stepper.
struct TargetAdjuster: View {
    @Binding var targetSpm: Int
    let presets = [150, 155, 160, 165, 170, 175, 180]

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("TARGET")
                    .pacerFont(11, .bold)
                    .tracking(2)
                    .foregroundStyle(Theme.textTertiary)
                Spacer()
                HStack(spacing: 18) {
                    Button {
                        targetSpm = max(120, targetSpm - 1)
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .pacerFont(36, design: .default)
                            .foregroundStyle(Theme.textPrimary, Theme.surfaceRaised)
                            .accessibilityLabel("Decrease target")
                    }
                    Text("\(targetSpm)")
                        .pacerFont(32, .heavy)
                        .monospacedDigit()
                        .foregroundStyle(Theme.accent)
                        .frame(minWidth: 66)
                        .contentTransition(.numericText())
                    Button {
                        targetSpm = min(200, targetSpm + 1)
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .pacerFont(36, design: .default)
                            .foregroundStyle(Theme.textPrimary, Theme.surfaceRaised)
                            .accessibilityLabel("Increase target")
                    }
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(presets, id: \.self) { preset in
                        Button {
                            withAnimation(.snappy) { targetSpm = preset }
                        } label: {
                            Text("\(preset)")
                                .pacerFont(15, .bold)
                                .monospacedDigit()
                                .padding(.horizontal, 14)
                                .frame(minHeight: 44)
                                .background(
                                    targetSpm == preset ? Theme.accent : Theme.surfaceRaised,
                                    in: Capsule()
                                )
                                .foregroundStyle(targetSpm == preset ? .black : Theme.textSecondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .pacerCard()
    }
}

/// Current track card with artwork, name, artist, live BPM readout.
struct NowPlayingCard: View {
    let track: PacerTrack?
    /// Cadence the audible music invites right now; nil when BPM is unknown.
    let audibleSpm: Double?
    let isPlaying: Bool

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(track: track, size: 54)
            VStack(alignment: .leading, spacing: 3) {
                Text(track?.name ?? "Nothing playing")
                    .pacerFont(16, .bold)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                Text(track?.artist ?? "")
                    .pacerFont(13, .medium)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            Spacer()
            if let current = audibleSpm, isPlaying {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(Int(current.rounded()))")
                        .pacerFont(22, .heavy)
                        .monospacedDigit()
                        .foregroundStyle(Theme.accentAlt)
                        .contentTransition(.numericText())
                    Text("SPM NOW")
                        .pacerFont(9, .bold)
                        .tracking(1)
                        .foregroundStyle(Theme.textTertiary)
                }
            } else if let bpm = track?.bpm {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(Int(bpm.rounded()))")
                        .pacerFont(22, .heavy)
                        .monospacedDigit()
                        .foregroundStyle(Theme.textSecondary)
                    Text("BPM")
                        .pacerFont(9, .bold)
                        .tracking(1)
                        .foregroundStyle(Theme.textTertiary)
                }
            }
        }
        .pacerCard()
    }
}

struct ArtworkView: View {
    let track: PacerTrack?
    let size: CGFloat

    var body: some View {
        Group {
            if let url = track?.artworkURL {
                AsyncImage(url: url) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    placeholder
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var placeholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Theme.accentAlt.opacity(0.7), Theme.accent.opacity(0.5)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    )
                )
            Image(systemName: "waveform")
                .pacerFont(size * 0.4, .bold, design: .default)
                .foregroundStyle(.white.opacity(0.85))
        }
    }
}

/// Adaptive Up Next queue — visibly reorders as the target cadence moves.
struct UpNextList: View {
    let queue: [RankedTrack]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("UP NEXT")
                .pacerFont(11, .bold)
                .tracking(2)
                .foregroundStyle(Theme.textTertiary)
            if queue.isEmpty {
                Text("Queue builds once cadence locks in")
                    .pacerFont(13)
                    .foregroundStyle(Theme.textTertiary)
            }
            ForEach(queue) { ranked in
                HStack(spacing: 10) {
                    ArtworkView(track: ranked.track, size: 36)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(ranked.track.name)
                            .pacerFont(14, .semibold)
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        Text(ranked.track.artist)
                            .pacerFont(12)
                            .foregroundStyle(Theme.textTertiary)
                            .lineLimit(1)
                    }
                    Spacer()
                    if let match = ranked.match {
                        Text(matchLabel(match))
                            .pacerFont(12, .bold)
                            .monospacedDigit()
                            .foregroundStyle(match.isGoodMatch ? Theme.accent : Theme.textTertiary)
                    } else {
                        Text("? BPM")
                            .pacerFont(12, .bold)
                            .foregroundStyle(Theme.textTertiary)
                    }
                }
            }
        }
        .pacerCard()
        .animation(.snappy, value: queue.map(\.id))
    }

    private func matchLabel(_ match: BpmMatch) -> String {
        let bpm = Int((match.perceivedBpm).rounded())
        if match.multiplier == 1 { return "\(bpm)" }
        if match.multiplier == 2 { return "\(bpm) ×2" }
        return "\(bpm) ×½"
    }
}

/// Developer diagnostics panel (hidden behind a toggle, never in the runner UI).
struct DiagnosticsPanel: View {
    let coordinator: RunCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("DIAGNOSTICS")
                .pacerFont(11, .bold)
                .tracking(2)
                .foregroundStyle(Theme.warn)

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                diagRow("source", coordinator.providerKind.rawValue)
                diagRow("engine", coordinator.engineState.rawValue)
                diagRow("raw", coordinator.rawSpm.map { String(format: "%.1f SPM", $0) } ?? "—")
                diagRow("smoothed", coordinator.smoothedSpm.map { String(format: "%.1f SPM", $0) } ?? "—")
                diagRow("engine target", coordinator.engineTargetSpm.map { "\($0) SPM" } ?? "—")
                diagRow("musical target", coordinator.musicalTargetSpm.map { "\($0) BPM" } ?? "—")
                diagRow("track BPM", trackBpmLabel)
                diagRow("multiplier", coordinator.plan.map { String(format: "%.1fx", $0.multiplier) } ?? "—")
                diagRow("rate asked", coordinator.plan.map { String(format: "%.3f", $0.rate) } ?? "—")
                diagRow("rate reported", String(format: "%.3f", coordinator.audibleRate))
                diagRow("rate measured", coordinator.measuredRate.map { String(format: "%.3f", $0) } ?? "—")
                diagRow("last delay", coordinator.lastLatency.map { String(format: "%.1f s", $0) } ?? "—")
                diagRow("suspended", String(format: "%.0f s", coordinator.suspendedTime))
                diagRow("audible", coordinator.audibleSpm.map { String(format: "%.1f SPM", $0) } ?? "—")
            }
            .pacerFont(12, .medium, design: .monospaced)
            .foregroundStyle(Theme.textSecondary)

            simulatorControls

            Divider().overlay(Theme.surfaceRaised)

            ForEach(coordinator.diagnostics.suffix(6).reversed()) { event in
                Text("\(event.at.formatted(date: .omitted, time: .standard))  \(event.text)")
                    .pacerFont(10, design: .monospaced)
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(2)
            }
        }
        .pacerCard()
    }

    private var trackBpmLabel: String {
        if let bpm = coordinator.currentTrack?.bpm {
            return String(format: "%.0f", bpm)
        }
        return "—"
    }

    private func diagRow(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(Theme.textTertiary)
            Text(value)
        }
    }

    @ViewBuilder
    private var simulatorControls: some View {
        if coordinator.providerKind == .simulator {
            VStack(alignment: .leading, spacing: 6) {
                Text("SIMULATED RUNNER")
                    .pacerFont(10, .bold)
                    .tracking(1)
                    .foregroundStyle(Theme.textTertiary)
                HStack(spacing: 8) {
                    ForEach([0, 150, 154, 162, 170, 180], id: \.self) { spm in
                        Button {
                            coordinator.simulatorProvider.targetSpm = Double(spm)
                        } label: {
                            Text(spm == 0 ? "Stop" : "\(spm)")
                                .pacerFont(12, .bold)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Theme.surfaceRaised, in: Capsule())
                                .foregroundStyle(spm == 0 ? Theme.warn : Theme.textSecondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}
