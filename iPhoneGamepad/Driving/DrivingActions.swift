import Foundation

/// What the player means. Independent of which controller output it is bound to.
enum DrivingAction: String, Codable, CaseIterable, Sendable {
    case handbrake, reverse, gearUp, gearDown, horn, leftIndicator, rightIndicator, hazards, headlights
    case camera, pause, lookBack, custom

    var label: String {
        switch self {
        case .handbrake: "Handbrake"
        case .reverse: "Reverse"
        case .gearUp: "Gear up"
        case .gearDown: "Gear down"
        case .horn: "Horn"
        case .leftIndicator: "Left indicator"
        case .rightIndicator: "Right indicator"
        case .hazards: "Hazard lights"
        case .headlights: "Headlights"
        case .camera: "Change camera"
        case .pause: "Pause / menu"
        case .lookBack: "Look behind"
        case .custom: "Custom"
        }
    }

    /// Short text drawn on the cockpit button.
    var buttonText: String {
        switch self {
        case .handbrake: "HANDBRAKE"
        case .reverse: "REVERSE"
        case .gearUp: "GEAR +"
        case .gearDown: "GEAR −"
        case .horn: "HORN"
        case .leftIndicator: "◀ INDICATOR"
        case .rightIndicator: "INDICATOR ▶"
        case .hazards: "HAZARDS"
        case .headlights: "LIGHTS"
        case .camera: "CAMERA"
        case .pause: "PAUSE"
        case .lookBack: "LOOK BACK"
        case .custom: "CUSTOM"
        }
    }
}

/// A digital output of the existing Xbox-compatible report. This list is the complete set:
/// additional on-screen buttons cannot create additional HID buttons.
enum ControllerOutput: String, Codable, CaseIterable, Sendable {
    case unbound, a, b, x, y, leftBumper, rightBumper, view, menu, guide, leftStickClick, rightStickClick
    case dpadUp, dpadRight, dpadDown, dpadLeft

    var label: String {
        switch self {
        case .unbound: "Unbound"
        case .a: "A"
        case .b: "B"
        case .x: "X"
        case .y: "Y"
        case .leftBumper: "LB"
        case .rightBumper: "RB"
        case .view: "View (Select)"
        case .menu: "Menu (Start)"
        case .guide: "Guide (Home)"
        case .leftStickClick: "LS click (L3)"
        case .rightStickClick: "RS click (R3)"
        case .dpadUp: "D-pad up"
        case .dpadRight: "D-pad right"
        case .dpadDown: "D-pad down"
        case .dpadLeft: "D-pad left"
        }
    }

    var shortLabel: String {
        switch self {
        case .unbound: "—"
        case .view: "VIEW"
        case .menu: "MENU"
        case .guide: "GUIDE"
        case .leftStickClick: "L3"
        case .rightStickClick: "R3"
        case .leftBumper: "LB"
        case .rightBumper: "RB"
        case .dpadUp: "D↑"
        case .dpadRight: "D→"
        case .dpadDown: "D↓"
        case .dpadLeft: "D←"
        default: label
        }
    }

    /// Reuses the touch gamepad's logical button numbers so the serializer's mapping stays the single source.
    var control: GamepadControl? {
        switch self {
        case .a: .a
        case .b: .b
        case .x: .x
        case .y: .y
        case .leftBumper: .l1
        case .rightBumper: .r1
        case .view: .select
        case .menu: .start
        case .guide: .home
        case .leftStickClick: .l3
        case .rightStickClick: .r3
        default: nil
        }
    }

    var isDpad: Bool { [.dpadUp, .dpadRight, .dpadDown, .dpadLeft].contains(self) }

    /// Sets every pressed output. The D-pad is one hat switch: adjacent directions combine into a
    /// diagonal and opposite directions cancel.
    static func apply(_ outputs: Set<ControllerOutput>, to report: inout GamepadReport) {
        for output in outputs {
            if let number = output.control?.buttonNumber { report.setButton(number, pressed: true) }
        }
        let vertical = (outputs.contains(.dpadUp) ? 1 : 0) - (outputs.contains(.dpadDown) ? 1 : 0)
        let horizontal = (outputs.contains(.dpadRight) ? 1 : 0) - (outputs.contains(.dpadLeft) ? 1 : 0)
        report.hat = hat(vertical: vertical, horizontal: horizontal)
    }

    static func hat(vertical: Int, horizontal: Int) -> UInt8 {
        switch (vertical, horizontal) {
        case (1, 0): 0
        case (1, 1): 1
        case (0, 1): 2
        case (-1, 1): 3
        case (-1, 0): 4
        case (-1, -1): 5
        case (0, -1): 6
        case (1, -1): 7
        default: 8
        }
    }
}

/// How a touch drives the bound output.
enum ActionBehavior: String, Codable, CaseIterable, Sendable {
    /// Pressed while the finger is down.
    case hold
    /// A fixed-length press on touch-down, independent of how long the finger stays.
    case tap
    /// Each tap latches or unlatches the controller button. This is the controller's state,
    /// not confirmed in-game state.
    case toggle

    var label: String {
        switch self {
        case .hold: "Hold"
        case .tap: "Tap (short press)"
        case .toggle: "Latch (tap to hold, tap to release)"
        }
    }

    var explanation: String {
        switch self {
        case .hold: "The controller button is pressed while your finger is on it."
        case .tap:
            "Each touch sends one \(Int(DrivingActionState.tapDuration * 1000)) ms press. Rapid taps are queued so each one reaches the game as a separate press."
        case .toggle:
            "Each tap latches or releases the controller button. The cockpit shows the controller's latch, not the game's state, which this app cannot read."
        }
    }
}

struct DrivingActionSlot: Codable, Equatable, Identifiable, Sendable {
    static let maximumNameLength = 16

    var id = UUID()
    var action: DrivingAction
    var customName = ""
    var output: ControllerOutput
    var behavior: ActionBehavior

    enum CodingKeys: String, CodingKey {
        case id, action, customName, output, behavior
    }

    var title: String {
        guard action == .custom else { return action.label }
        let trimmed = customName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? action.label : trimmed
    }

    var buttonText: String { action == .custom ? title.uppercased() : action.buttonText }

    func validated() -> DrivingActionSlot {
        var slot = self
        slot.customName = String(customName.prefix(Self.maximumNameLength))
        return slot
    }
}

extension DrivingActionSlot {
    /// Unknown or missing values fall back to safe defaults (an unknown output becomes unbound).
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decode(UUID.self, forKey: .id)) ?? UUID()
        action = (try? container.decode(DrivingAction.self, forKey: .action)) ?? .custom
        customName = (try? container.decode(String.self, forKey: .customName)) ?? ""
        output = (try? container.decode(ControllerOutput.self, forKey: .output)) ?? ControllerOutput.unbound
        behavior = (try? container.decode(ActionBehavior.self, forKey: .behavior)) ?? .hold
    }
}

/// Aggregates every active source of each output. A shared output stays pressed until its last
/// source releases, so lifting one finger never releases another control's press.
struct DrivingActionState: Equatable, Sendable {
    static let tapDuration = 0.1
    static let tapGap = 0.06
    static let maximumQueuedTaps = 3

    struct Pulse: Equatable, Sendable {
        var pressedUntil: Double
        var releasedUntil: Double
        var queued = 0
    }

    private(set) var now = 0.0
    /// Finger → slot it is touching (for drawing).
    private(set) var touching: [Int: UUID] = [:]
    /// Finger → hold-behavior slot it keeps pressed.
    private(set) var holding: [Int: UUID] = [:]
    private(set) var pulses: [UUID: Pulse] = [:]
    private(set) var latched: Set<UUID> = []

    var hasPendingPulses: Bool { !pulses.isEmpty }

    mutating func press(_ slot: DrivingActionSlot, finger: Int, at time: Double) {
        advance(to: time)
        touching[finger] = slot.id
        switch slot.behavior {
        case .hold:
            holding[finger] = slot.id
        case .tap:
            if var pulse = pulses[slot.id] {
                pulse.queued = min(Self.maximumQueuedTaps, pulse.queued + 1)
                pulses[slot.id] = pulse
            } else {
                pulses[slot.id] = Pulse(
                    pressedUntil: time + Self.tapDuration, releasedUntil: time + Self.tapDuration + Self.tapGap)
            }
        case .toggle:
            if latched.remove(slot.id) == nil { latched.insert(slot.id) }
        }
    }

    mutating func release(finger: Int) {
        touching.removeValue(forKey: finger)
        holding.removeValue(forKey: finger)
    }

    /// Expires or restarts tap pulses. Returns true while pulses remain.
    @discardableResult
    mutating func advance(to time: Double) -> Bool {
        now = max(now, time)
        for (id, original) in pulses {
            var pulse = original
            var finished = false
            while now >= pulse.releasedUntil {
                guard pulse.queued > 0 else {
                    finished = true
                    break
                }
                pulse.queued -= 1
                let start = pulse.releasedUntil
                pulse.pressedUntil = start + Self.tapDuration
                pulse.releasedUntil = start + Self.tapDuration + Self.tapGap
            }
            pulses[id] = finished ? nil : pulse
        }
        return !pulses.isEmpty
    }

    mutating func reset() {
        touching.removeAll()
        holding.removeAll()
        pulses.removeAll()
        latched.removeAll()
    }

    func isTouched(_ id: UUID) -> Bool { touching.values.contains(id) }
    func isLatched(_ id: UUID) -> Bool { latched.contains(id) }

    /// The slot currently presses its output.
    func isEngaged(_ id: UUID) -> Bool {
        if holding.values.contains(id) || latched.contains(id) { return true }
        guard let pulse = pulses[id] else { return false }
        return now < pulse.pressedUntil
    }

    func outputs(for slots: [DrivingActionSlot]) -> Set<ControllerOutput> {
        Set(slots.filter { $0.output != .unbound && isEngaged($0.id) }.map(\.output))
    }
}

struct BindingIssue: Equatable, Identifiable, Sendable {
    enum Severity: Sendable { case warning, note }
    var severity: Severity
    var message: String
    var id: String { message }
}

enum DrivingBindingValidator {
    static func issues(for slots: [DrivingActionSlot]) -> [BindingIssue] {
        var issues: [BindingIssue] = []
        let bound = slots.filter { $0.output != .unbound }
        for output in ControllerOutput.allCases where output != .unbound {
            let sharing = bound.filter { $0.output == output }
            guard sharing.count > 1 else { continue }
            let names = sharing.map(\.title).joined(separator: ", ")
            issues.append(
                BindingIssue(
                    severity: .warning,
                    message:
                        "\(names) all press \(output.label). The game receives one button and cannot tell them apart; it stays pressed until every one of them is released."
                ))
        }
        for slot in slots where slot.output == .unbound {
            issues.append(
                BindingIssue(severity: .note, message: "\(slot.title) is unbound and sends nothing."))
        }
        if bound.contains(where: { $0.output == .guide }) {
            issues.append(
                BindingIssue(
                    severity: .warning,
                    message:
                        "Guide (Home) may be taken by macOS before a game sees it. This has not been verified."))
        }
        let outputs = Set(bound.map(\.output))
        if outputs.isSuperset(of: [.dpadLeft, .dpadRight]) || outputs.isSuperset(of: [.dpadUp, .dpadDown]) {
            issues.append(
                BindingIssue(
                    severity: .note,
                    message:
                        "Opposite D-pad directions cancel when pressed together: the controller's D-pad reports one direction (or a diagonal) at a time."
                ))
        }
        if slots.contains(where: { $0.behavior == .toggle }) {
            issues.append(
                BindingIssue(
                    severity: .note,
                    message:
                        "Latched buttons show the controller's state. The app cannot read the game, so in-game state can differ."
                ))
        }
        return issues
    }
}
