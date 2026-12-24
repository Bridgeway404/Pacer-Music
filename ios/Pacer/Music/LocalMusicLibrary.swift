import AVFoundation
import Foundation
import MediaPlayer
import PacerKit

/// Songs the runner added: files copied into the app, or DRM-free songs
/// referenced in the iPhone's music library. Tempo is analyzed on-device.
@MainActor
@Observable
final class LocalMusicLibrary {
    struct Item: Codable, Identifiable, Sendable {
        var id: String
        var title: String
        var artist: String
        /// File inside `directory`, for imported files.
        var fileName: String?
        /// ipod-library:// URL, for songs referenced in the music library.
        var assetURL: URL?
        var durationMs: Int?
        var bpm: Double?
        /// nil once the runner has confirmed or corrected the BPM.
        var confidence: Double?

        /// The estimate is shaky enough to ask the runner to check it.
        var needsReview: Bool { bpm == nil || (confidence ?? 1) < 0.15 }
    }

    private(set) var items: [Item] = []
    /// "Analyzing 3 of 12"; nil when idle.
    private(set) var progress: String?
    private(set) var problem: String?

    private let directory: URL
    private var indexURL: URL { directory.appendingPathComponent("library.json") }

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Music", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: indexURL),
           let saved = try? JSONDecoder().decode([Item].self, from: data) {
            items = saved
        }
    }

    var tracks: [PacerTrack] {
        items.map {
            PacerTrack(
                id: $0.id, provider: .local, providerTrackID: $0.id,
                name: $0.title, artist: $0.artist, durationMs: $0.durationMs, bpm: $0.bpm
            )
        }
    }

    func url(for id: String) -> URL? {
        guard let item = items.first(where: { $0.id == id }) else { return nil }
        if let name = item.fileName {
            let url = directory.appendingPathComponent(name)
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
        return item.assetURL
    }

    func importFiles(_ urls: [URL]) async {
        problem = nil
        var failed: [String] = []
        for (index, url) in urls.enumerated() {
            progress = "Analyzing \(index + 1) of \(urls.count)"
            do {
                try await importFile(url)
            } catch {
                failed.append(url.lastPathComponent)
            }
        }
        progress = nil
        if !failed.isEmpty {
            problem = "Could not add \(failed.joined(separator: ", ")). Protected or unsupported audio cannot be used."
        }
    }

    private func importFile(_ url: URL) async throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let id = "local:\(UUID().uuidString)"
        let ext = url.pathExtension.isEmpty ? "m4a" : url.pathExtension
        let name = "\(UUID().uuidString).\(ext)"
        let copy = directory.appendingPathComponent(name)
        try FileManager.default.copyItem(at: url, to: copy)
        do {
            // Opening it is the real test: protected and broken files throw.
            let file = try AVAudioFile(forReading: copy)
            let (title, artist) = await Self.metadata(of: copy)
            let estimate = await TempoAnalyzer.estimate(url: copy)
            items.append(Item(
                id: id,
                title: title ?? url.deletingPathExtension().lastPathComponent,
                artist: artist ?? "",
                fileName: name,
                durationMs: Int(Double(file.length) / file.processingFormat.sampleRate * 1000),
                bpm: estimate?.bpm,
                confidence: estimate?.confidence ?? 0
            ))
            save()
        } catch {
            try? FileManager.default.removeItem(at: copy)
            throw error
        }
    }

    /// Songs picked from the iPhone's music library (purchases, CD rips).
    func addLibrarySongs(_ songs: [MPMediaItem]) async {
        problem = nil
        var skipped = 0
        for (index, song) in songs.enumerated() {
            progress = "Analyzing \(index + 1) of \(songs.count)"
            let id = "ipod:\(song.persistentID)"
            guard !items.contains(where: { $0.id == id }) else { continue }
            guard !song.hasProtectedAsset, let url = song.assetURL else {
                skipped += 1
                continue
            }
            let tagged = song.beatsPerMinute > 0 ? Double(song.beatsPerMinute) : nil
            let estimate = tagged == nil ? await TempoAnalyzer.estimate(url: url) : nil
            items.append(Item(
                id: id, title: song.title ?? "Unknown", artist: song.artist ?? "",
                assetURL: url, durationMs: Int(song.playbackDuration * 1000),
                bpm: tagged ?? estimate?.bpm,
                confidence: tagged == nil ? (estimate?.confidence ?? 0) : nil
            ))
            save()
        }
        progress = nil
        if skipped > 0 {
            problem = "\(skipped) song\(skipped == 1 ? " is" : "s are") copy-protected or not downloaded and could not be added."
        }
    }

    func setBpm(_ bpm: Double, for id: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].bpm = bpm
        items[index].confidence = nil
        save()
    }

    func remove(id: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        if let name = items[index].fileName {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
        items.remove(at: index)
        save()
    }

    private func save() {
        do {
            try JSONEncoder().encode(items).write(to: indexURL, options: .atomic)
        } catch {
            problem = "Could not save your music list: \(error.localizedDescription)"
        }
    }

    private static func metadata(of url: URL) async -> (String?, String?) {
        guard let items = try? await AVURLAsset(url: url).load(.commonMetadata) else { return (nil, nil) }
        func text(_ id: AVMetadataIdentifier) async -> String? {
            guard let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: id).first else {
                return nil
            }
            return try? await item.load(.stringValue)
        }
        return (await text(.commonIdentifierTitle), await text(.commonIdentifierArtist))
    }
}
