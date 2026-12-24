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

                    Section {
                        Toggle("Record run diagnostics", isOn: $coordinator.recordsDiagnostics)
                        NavigationLink("Saved logs") { LogListView() }
                        Toggle("Show live panel on Run screen", isOn: $showDiagnostics)
                    } header: {
                        Text("Diagnostics")
                    } footer: {
                        Text("Records cadence, targets, tempo, delays and errors once a second. Stays on this iPhone until you share it. Contains song titles but no location.")
                    }
                    .listRowBackground(Theme.surface)

                    Section {
                        Toggle("Locked-screen helper", isOn: $coordinator.keepsAwakeWhenLocked)
                            .disabled(coordinator.isActive)
                    } footer: {
                        Text("Turn on if a log shows that iOS suspended Pacer. It uses location access to stay awake while locked; your location is not stored or sent. Uses more battery.")
                    }
                    .listRowBackground(Theme.surface)

                    Section("Developer") {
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
