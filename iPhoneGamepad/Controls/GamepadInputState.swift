import CoreGraphics
import Foundation

struct GamepadContact {
    var control: GamepadControl
    var x: Double = 0
    var y: Double = 0
    var pressure: Double = 1
}

/// Right-stick (camera and aim) response for the Standard Controller.
///
/// A touch stick has very little thumb travel, so a linear response turns a few points of movement
/// into a fast camera. This applies a round dead zone, a response curve (exponent; 1 is linear,
/// higher keeps small movements slow while full push still reaches the top speed), and a speed
/// limit (the output at full push). Output uses the report's full axis resolution.
struct AimTuning: Equatable, Sendable {
    static let speedRange = 0.2...1.0
    static let curveRange = 1.0...3.0
    static let deadZoneRange = 0.0...0.25

    var speed = 0.7
    var curve = 2.0
    var deadZone = 0.05

    static let standard = AimTuning()
    /// Linear and full speed, close to the original right stick (whose dead zone was per axis).
    static let direct = AimTuning(speed: 1, curve: 1, deadZone: 0.1)

    init(speed: Double = 0.7, curve: Double = 2.0, deadZone: Double = 0.05) {
        self.speed = Self.limit(speed, to: Self.speedRange)
        self.curve = Self.limit(curve, to: Self.curveRange)
        self.deadZone = Self.limit(deadZone, to: Self.deadZoneRange)
    }

    private static func limit(_ value: Double, to range: ClosedRange<Double>) -> Double {
        value.isFinite ? min(range.upperBound, max(range.lowerBound, value)) : range.lowerBound
    }

    /// Stick position (-1...1 per axis, +y down) to shaped output, keeping the push direction.
    func shape(x: Double, y: Double) -> (x: Double, y: Double) {
        guard x.isFinite, y.isFinite else { return (0, 0) }
        let length = hypot(x, y)
        let magnitude = min(1, length)
        guard magnitude > deadZone, length > 0 else { return (0, 0) }
        let travel = (magnitude - deadZone) / (1 - deadZone)
        let output = pow(travel, curve) * speed
        return (x / length * output, y / length * output)
    }
}

/// Touch ownership preserves held inputs while other fingers press, move or lift.
struct GamepadInputState {
    private(set) var contacts: [Int: GamepadContact] = [:]
    /// Right-stick response. `nil` keeps the original linear, per-axis behavior.
    var aim: AimTuning? = nil
    mutating func set(_ contact: GamepadContact, for id: Int) { contacts[id] = contact }
    mutating func remove(_ id: Int) { contacts.removeValue(forKey: id) }
    mutating func reset() { contacts.removeAll() }

    var report: GamepadReport {
        var result = GamepadReport.zero
        for contact in contacts.values {
            if let number = contact.control.buttonNumber { result.setButton(number, pressed: true) }
            switch contact.control {
            case .leftStick:
                result.leftX = Self.axis(contact.x)
                result.leftY = Self.axis(contact.y)
            case .rightStick:
                if let aim {
                    let shaped = aim.shape(x: contact.x, y: contact.y)
                    result.rightXValue = GamepadReport.axisValue(shaped.x)
                    result.rightYValue = GamepadReport.axisValue(shaped.y)
                } else {
                    result.rightX = Self.axis(contact.x)
                    result.rightY = Self.axis(contact.y)
                }
            case .l2:
                result.leftTrigger = max(result.leftTrigger, UInt8((max(0, min(1, contact.pressure)) * 255).rounded()))
            case .r2:
                result.rightTrigger = max(
                    result.rightTrigger, UInt8((max(0, min(1, contact.pressure)) * 255).rounded()))
            case .dpad:
                if hypot(contact.x, contact.y) > 0.23 {
                    let angle = atan2(contact.x, -contact.y)
                    result.hat = UInt8((Int((angle / (.pi / 4)).rounded()) + 8) % 8)
                }
            default: break
            }
        }
        return result
    }

    static func stickContact(
        _ control: GamepadControl, point: CGPoint, frame: CGRect,
        origin: CGPoint, floating: Bool
    ) -> GamepadContact {
        let center = floating ? origin : CGPoint(x: frame.midX, y: frame.midY)
        let travel = max(1, frame.width * 0.32)
        let x = (point.x - center.x) / travel
        let y = (point.y - center.y) / travel
        let magnitude = max(1, hypot(x, y))
        return GamepadContact(control: control, x: x / magnitude, y: y / magnitude)
    }

    private static func axis(_ value: Double) -> Int8 {
        let clamped = max(-1, min(1, value))
        let magnitude = abs(clamped)
        guard magnitude > 0.10 else { return 0 }
        let adjusted = (magnitude - 0.10) / 0.90
        return Int8((adjusted * (clamped < 0 ? -127 : 127)).rounded())
    }
}
