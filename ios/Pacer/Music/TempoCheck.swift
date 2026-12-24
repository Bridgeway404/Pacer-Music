import Foundation
import PacerKit

/// Answers one question on this iPhone, with this subscription: does Apple's
/// player really play faster and slower, or does it only accept the command?
/// It compares the rate the player reports with how fast the song position
/// moves. Pitch cannot be measured by an app, so the runner judges that by ear.
@MainActor
@Observable
final class TempoCheck {
    struct Step: Identifiable {
        let id = UUID()
        let requested: Double
        let reported: Double
        let measured: Double?
        /// "background" means the phone was locked during this step.
        let app: String
        /// The steps differ by 0.10, so 0.04 still separates them clearly.
        var obeyed: Bool { measured.map { abs($0 - requested) <= 0.04 } ?? false }
    }

    private(set) var isRunning = false
    private(set) var stage = ""
    private(set) var steps: [Step] = []
    private(set) var verdict: String?
    private(set) var passed = false
    private(set) var reportURL: URL?

    static let rates = [1.0, 1.10, 0.90]

    func run(track: PacerTrack, on player: any MusicProviding) async {
        guard !isRunning else { return }
        isRunning = true
        steps = []
        verdict = nil
        passed = false
        reportURL = nil
        defer { isRunning = false }
        do {
            stage = "Starting \(track.name)…"
            try await player.play(track: track, rate: 1, upcoming: [])
            for rate in Self.rates {
                stage = "Listening at \(Self.percent(rate)) speed"
                await player.setRate(rate, ramp: 0)
                try await Task.sleep(for: .seconds(2)) // let the player settle
                var meter = RateMeter(window: 10, minimum: 6)
                for _ in 0..<16 {
                    if let position = player.position { meter.add(position: position, at: Date()) }
                    try await Task.sleep(for: .milliseconds(500))
                }
                steps.append(Step(requested: rate, reported: player.audibleRate, measured: meter.rate, app: DeviceInfo.appState))
            }
            passed = steps.count == Self.rates.count && steps.allSatisfy(\.obeyed)
            verdict = Self.verdict(for: steps)
        } catch is CancellationError {
            verdict = nil
        } catch {
            verdict = "The song could not be played: \(error.localizedDescription)"
        }
        await player.stopPlayback()
        stage = ""
        if let verdict { reportURL = try? LocalSessionStore.saveReport(report(track: track, verdict: verdict)) }
    }

    static func verdict(for steps: [Step]) -> String {
        guard let normal = steps.first, normal.measured != nil, steps.count == rates.count else {
            return "No result: the song did not play long enough."
        }
        guard normal.obeyed else {
            return "No result: normal speed already measured wrong, so this measurement cannot be trusted. Try another song."
        }
        if steps.allSatisfy(\.obeyed) {
            return "Tempo control works here: the song really sped up and slowed down. Did voices keep their normal height?"
        }
        if steps.dropFirst().allSatisfy({ abs($0.reported - $0.requested) <= 0.03 }) {
            return "The player accepted the change but did not play it. Pacer can only choose songs by tempo here."
        }
        return "Apple Music refused the tempo change. Pacer can only choose songs by tempo here."
    }

    static func percent(_ rate: Double) -> String { "\(Int((rate * 100).rounded()))%" }

    private func report(track: PacerTrack, verdict: String) -> String {
        var lines = ["Apple Music tempo check, \(Date().formatted())", DeviceInfo.line, "Song: \(track.name)", ""]
        lines += steps.map {
            String(
                format: "requested %.2f, reported %.2f, measured %@, app %@", $0.requested, $0.reported,
                $0.measured.map { String(format: "%.3f", $0) } ?? "none", $0.app
            )
        }
        return (lines + ["", verdict, ""]).joined(separator: "\n")
    }
}
