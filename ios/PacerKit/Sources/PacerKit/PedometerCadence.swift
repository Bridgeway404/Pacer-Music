import Foundation

/// Turns cumulative pedometer reports into cadence samples.
///
/// `CMPedometerData.numberOfSteps` counts from the moment updates started, so
/// steps ÷ (end − start) is the average cadence of the *whole run*. When the
/// system has no instantaneous cadence (which is also what happens around a
/// stop), using that average would keep reporting a healthy running cadence
/// for a runner who is standing still. This type looks only at the steps
/// added since the previous report.
public struct PedometerCadence: Sendable {
    private var lastSteps = 0
    private var lastEnd: Date?
    /// Step deltas over less than this are too quantized to be useful.
    public var minInterval: TimeInterval = 1

    public init() {}

    /// Returns SPM, 0 for "no steps", or nil when the report says nothing useful.
    public mutating func spm(
        cumulativeSteps: Int, start: Date, end: Date, stepsPerSecond: Double?
    ) -> Double? {
        let from = lastEnd ?? start
        let seconds = end.timeIntervalSince(from)
        let steps = cumulativeSteps - lastSteps

        if let stepsPerSecond, stepsPerSecond > 0 {
            lastSteps = cumulativeSteps
            lastEnd = end
            return stepsPerSecond * 60
        }
        guard seconds >= minInterval else { return nil }
        lastSteps = cumulativeSteps
        lastEnd = end
        return max(0, Double(steps) / seconds * 60)
    }
}
