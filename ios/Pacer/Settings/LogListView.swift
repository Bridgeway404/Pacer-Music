import SwiftUI

/// Every recorded log, newest first, ready to share.
struct LogListView: View {
    @State private var logs: [URL] = []

    var body: some View {
        List {
            if logs.isEmpty {
                Text("No logs yet. Finish a run and its log appears here.")
                    .foregroundStyle(Theme.textSecondary)
                    .listRowBackground(Theme.surface)
            } else {
                Section {
                    ShareLink(items: logs) { Label("Share all", systemImage: "square.and.arrow.up.on.square") }
                }
                .listRowBackground(Theme.surface)
            }
            ForEach(logs, id: \.self) { url in
                ShareLink(item: url) {
                    HStack {
                        Text(url.deletingPathExtension().lastPathComponent)
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        Image(systemName: "square.and.arrow.up")
                    }
                }
                .listRowBackground(Theme.surface)
            }
            .onDelete { offsets in
                offsets.forEach { try? FileManager.default.removeItem(at: logs[$0]) }
                logs.remove(atOffsets: offsets)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.backgroundGradient.ignoresSafeArea())
        .navigationTitle("Saved logs")
        .onAppear { logs = LocalSessionStore.logs() }
    }
}
