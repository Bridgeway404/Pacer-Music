import AVFoundation
import PacerKit

/// Reads a stretch of a local audio file and estimates its tempo on-device.
enum TempoAnalyzer {
    static func estimate(url: URL) async -> BpmEstimator.Estimate? {
        await Task.detached(priority: .userInitiated) {
            guard let (samples, rate) = try? monoExcerpt(url: url) else { return nil }
            return BpmEstimator.estimate(samples: samples, sampleRate: rate)
        }.value
    }

    /// Up to 90 s from the body of the song (intros often have no beat),
    /// downmixed and decimated to roughly 11 kHz.
    static func monoExcerpt(url: URL, seconds: Double = 90) throws -> ([Float], Double) {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let wanted = AVAudioFramePosition(seconds * format.sampleRate)
        let start = max(0, min(file.length / 4, file.length - wanted))
        file.framePosition = start
        let factor = max(1, Int((format.sampleRate / 11_025).rounded()))
        var out: [Float] = []
        out.reserveCapacity(Int(min(wanted, file.length)) / factor + 1)

        let chunk = AVAudioFrameCount(factor * 8192)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return ([], 0) }
        var left = min(wanted, file.length - start)
        while left > 0 {
            try file.read(into: buffer, frameCount: AVAudioFrameCount(min(AVAudioFramePosition(chunk), left)))
            let frames = Int(buffer.frameLength)
            guard frames > 0, let channels = buffer.floatChannelData else { break }
            left -= AVAudioFramePosition(frames)
            let channelCount = Int(format.channelCount)
            var i = 0
            while i + factor <= frames {
                var sum: Float = 0
                for c in 0..<channelCount {
                    for j in i..<(i + factor) { sum += channels[c][j] }
                }
                out.append(sum / Float(factor * channelCount))
                i += factor
            }
        }
        return (out, format.sampleRate / Double(factor))
    }
}
