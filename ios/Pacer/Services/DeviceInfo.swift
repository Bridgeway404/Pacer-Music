import AVFoundation
import UIKit

/// What a tester would otherwise have to write down. No names or identifiers.
@MainActor
enum DeviceInfo {
    static var line: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        return "Pacer \(version), \(model), iOS \(UIDevice.current.systemVersion)"
    }

    private static var model: String {
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    /// Kind of output ("BluetoothA2DPOutput"), never the headphones' name.
    static var output: String {
        AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType.rawValue).joined(separator: "+")
    }

    static var battery: String {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel
        return level < 0 ? "unknown" : "\(Int((level * 100).rounded()))%"
    }

    static var appState: String {
        switch UIApplication.shared.applicationState {
        case .active: "active"
        case .inactive: "inactive"
        case .background: "background"
        @unknown default: "unknown"
        }
    }
}
