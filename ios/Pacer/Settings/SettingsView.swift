import SwiftUI
import PacerKit

/// Cadence source and developer options. Music is chosen on the Run screen.
struct SettingsView: View {
    @Environment(RunCoordinator.self) private var coordinator
    @AppStorage("showDiagnostics") private var showDiagnostics = false
    @AppStorage("hasOnboarded") private var hasOnboarded = true

    var body: some View {
        @Bindable var coordinator = coordinator

        NavigationStack {
            ZStack {
                Theme.backgroundGradient.ignoresSafeArea()
                List {
                    Section("Cadence") {
                        Picker("Source", selection: $coordinator.providerKind) {
                            ForEach(CadenceProviderKind.allCases) { kind in
                                Text(label(for: kind)).tag(kind)
                            }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                        .disabled(coordinator.isActive)
                        if coordinator.providerKind == .coreMotion, !CoreMotionCadenceProvider.isAvailable {
                            Label(
                                "This device cannot measure cadence. Use the simulated runner to try Pacer.",
                                systemImage: "exclamationmark.triangle"
                            )
                            .font(.footnote)
                            .foregroundStyle(Theme.warn)
                        }
                    }
                    .listRowBackground(Theme.surface)

                    Section("\(coordinator.musicSource.rawValue): good to know") {
                        ForEach(coordinator.activeMusicProvider.capabilities.limitations, id: \.self) { note in
                            Text(note)
                                .font(.footnote)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .listRowBackground(Theme.surface)

                    Section("Developer") {
                        Toggle("Diagnostics panel", isOn: $showDiagnostics)
                        Button("Replay onboarding") { hasOnboarded = false }
                            .foregroundStyle(Theme.accentAlt)
                    }
                    .listRowBackground(Theme.surface)
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Settings")
        }
        .preferredColorScheme(.dark)
    }

    private func label(for kind: CadenceProviderKind) -> String {
        switch kind {
        case .coreMotion: "iPhone Motion (recommended)"
        case .simulator: "Simulated runner (demo)"
        case .tap: "Tap each step"
        }
    }
}
