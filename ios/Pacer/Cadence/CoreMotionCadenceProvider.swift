import CoreMotion
import Foundation
import PacerKit

/// Live cadence from the iPhone's motion coprocessor (CMPedometer). Works in
/// any orientation or pocket and costs very little battery, because the
/// system does the step detection. Reports arrive every ~2.5–3 s.
final class CoreMotionCadenceProvider: CadenceProviding {
    let id: CadenceSource = .coreMotion
    let label = "iPhone Motion"
    var onFailure: ((CadenceProviderError) -> Void)?

    static let deniedMessage = "Pacer needs Motion & Fitness access to feel your cadence."

    private let pedometer = CMPedometer()
    private var cadence = PedometerCadence()
    private var continuation: AsyncStream<CadenceSample>.Continuation?
    private var stream: AsyncStream<CadenceSample>?

    var cadenceStream: AsyncStream<CadenceSample> {
        if let stream { return stream }
        let (newStream, continuation) = AsyncStream.makeStream(of: CadenceSample.self)
        self.stream = newStream
        self.continuation = continuation
        return newStream
    }

    static var isAvailable: Bool { CMPedometer.isCadenceAvailable() }

    func start() async throws {
        guard Self.isAvailable else {
            throw CadenceProviderError.unavailable("This device cannot measure running cadence.")
        }
        switch CMPedometer.authorizationStatus() {
        case .denied, .restricted:
            throw CadenceProviderError.permissionDenied(Self.deniedMessage)
        default:
            break
        }

        _ = cadenceStream // ensure the continuation exists before events flow
        cadence = PedometerCadence()
        // The first call shows the permission prompt; a refusal arrives as an
        // error in this handler, not as a thrown error.
        pedometer.startUpdates(from: Date()) { [weak self] data, error in
            guard let self else { return }
            if let error {
                let denied = (error as NSError).domain == CMErrorDomain
                    && (error as NSError).code == Int(CMErrorMotionActivityNotAuthorized.rawValue)
                self.onFailure?(denied
                    ? .permissionDenied(Self.deniedMessage)
                    : .unavailable("Cadence stopped: \(error.localizedDescription)"))
                return
            }
            guard let data, let spm = self.cadence.spm(
                cumulativeSteps: data.numberOfSteps.intValue,
                start: data.startDate, end: data.endDate,
                stepsPerSecond: data.currentCadence?.doubleValue
            ) else { return }
            self.continuation?.yield(CadenceSample(capturedAt: Date(), spm: spm, source: .coreMotion))
        }
    }

    func stop() {
        pedometer.stopUpdates()
        continuation?.finish()
        continuation = nil
        stream = nil
    }
}
