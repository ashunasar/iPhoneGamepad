import Foundation

enum GamepadSettings {
    static let advertisedNameKey = "Gamepad.advertisedName"
    static let developerModeKey = "Gamepad.developerLogging"
    static let knownHostsKey = "Gamepad.knownHosts"
    static let connectedHostsKey = "Gamepad.connectedHosts"
    static let forgivingKey = "Gamepad.forgiving"
    static let hapticsKey = "Gamepad.haptics"
    static let controllerModeKey = "Gamepad.controllerMode"

    static func registerDefaults() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: [
            advertisedNameKey: "iPhone Gamepad",
            hapticsKey: true,
        ])
    }
}

/// Which surface is active. Independent of the Standard/Forgiving touch setting.
enum ControllerMode: String, CaseIterable {
    case standard, cockpit

    var label: String {
        switch self {
        case .standard: "Standard Controller"
        case .cockpit: "Driving Cockpit"
        }
    }

    var shortLabel: String {
        switch self {
        case .standard: "Gamepad"
        case .cockpit: "Cockpit"
        }
    }
}
