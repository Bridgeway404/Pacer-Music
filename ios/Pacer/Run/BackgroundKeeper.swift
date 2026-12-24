import CoreLocation
import Foundation

/// Optional locked-screen helper.
///
/// With Pacer Beats and My Music the app itself produces audio, which keeps
/// iOS from suspending it. With Apple Music a system player does, and Apple
/// documents only that the *music* continues. If iOS suspends Pacer it stops
/// measuring steps. A running app may use background location to stay awake;
/// positions are discarded unread.
///
/// This is a field-test aid. Before any App Store release it should give way
/// to HKWorkoutSession, or to location the runner actually benefits from.
@MainActor
final class BackgroundKeeper: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var wanted = false
    var onProblem: ((String) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.activityType = .fitness
        manager.pausesLocationUpdatesAutomatically = false
    }

    func start() {
        wanted = true
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else {
            apply()
        }
    }

    func stop() {
        wanted = false
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
    }

    private func apply() {
        guard wanted else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            manager.allowsBackgroundLocationUpdates = true
            manager.showsBackgroundLocationIndicator = true
            manager.startUpdatingLocation()
        case .denied, .restricted:
            onProblem?("The locked-screen helper needs location access. Turn it on in Settings, or switch the helper off.")
        default:
            break
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in self.apply() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {}
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
