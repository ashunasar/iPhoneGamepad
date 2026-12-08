import CoreGraphics
import Foundation

/// Shapes a raw steering value (-1...1, positive is right) into the value sent on the left stick X axis.
/// Order: invert, dead zone, response curve, sensitivity, clamp.
struct SteeringTuning: Codable, Equatable, Sendable {
    static let sensitivityRange = 0.5...2.0
    static let deadZoneRange = 0.0...0.3
    static let linearityRange = 0.5...3.0

    /// Gain after the dead zone and curve. Above 1 reaches full lock with less input;
    /// below 1 limits the maximum output to this fraction.
    var sensitivity = 1.0
    /// Fraction of input travel around center that produces no output.
    var deadZone = 0.02
    /// Response exponent: 1 is linear, above 1 gives finer control near center, below 1 is sharper.
    var linearity = 1.0
    var inverted = false

    func shape(_ raw: Double) -> Double {
        guard raw.isFinite else { return 0 }
        let value = max(-1, min(1, inverted ? -raw : raw))
        let zone = Self.deadZoneRange.clamp(deadZone)
        let magnitude = abs(value)
        guard magnitude > zone else { return 0 }
        let normalized = (magnitude - zone) / (1 - zone)
        let curved = pow(normalized, Self.linearityRange.clamp(linearity))
        let output = min(1, curved * Self.sensitivityRange.clamp(sensitivity))
        return value < 0 ? -output : output
    }
}

/// Settings specific to the on-screen wheel.
struct WheelTuning: Codable, Equatable, Sendable {
    static let rotationRange = 90.0...1080.0
    static let returnSpeedRange = 90.0...3600.0

    /// Total lock-to-lock rotation in degrees. 540 means ±270° from center.
    var rotationDegrees = 540.0
    /// Degrees per second the wheel turns back toward center after a normal release.
    var returnSpeed = 1200.0

    var halfRange: Double { Self.rotationRange.clamp(rotationDegrees) / 2 }
}

/// Converts a finger's circular drag around the wheel center into an accumulated wheel angle.
/// The wheel never jumps on touch-down: only angular movement after the grab rotates it.
struct SteeringWheelTracker: Equatable, Sendable {
    var tuning = WheelTuning()
    /// Current wheel angle in degrees; positive is clockwise (steer right).
    private(set) var angle = 0.0
    private(set) var isHeld = false
    private var lastTouchAngle: Double?

    /// Fraction of the wheel radius around the center where finger angle is too unstable to use.
    static let centerFraction = 0.2

    /// Wheel output before shaping, -1...1.
    var normalized: Double { max(-1, min(1, angle / tuning.halfRange)) }

    mutating func grab(at point: CGPoint, center: CGPoint, radius: CGFloat) {
        isHeld = true
        lastTouchAngle = Self.touchAngle(point, center: center, radius: radius)
    }

    mutating func drag(to point: CGPoint, center: CGPoint, radius: CGFloat) {
        guard isHeld else { return }
        guard let current = Self.touchAngle(point, center: center, radius: radius) else {
            // Re-anchor on leaving the center region instead of applying a large delta.
            lastTouchAngle = nil
            return
        }
        if let last = lastTouchAngle {
            angle = max(-tuning.halfRange, min(tuning.halfRange, angle + Self.wrap(current - last)))
        }
        lastTouchAngle = current
    }

    /// Normal lift: the wheel returns to center over time via `advance`.
    mutating func release() {
        isHeld = false
        lastTouchAngle = nil
    }

    /// Cancellation, mode change, or leaving gameplay: center immediately.
    mutating func neutralize() {
        release()
        angle = 0
    }

    /// Advances return-to-center; returns true while still moving.
    @discardableResult
    mutating func advance(by seconds: Double) -> Bool {
        angle = max(-tuning.halfRange, min(tuning.halfRange, angle))
        guard !isHeld, angle != 0, seconds > 0 else { return false }
        let step = WheelTuning.returnSpeedRange.clamp(tuning.returnSpeed) * seconds
        angle = abs(angle) <= step ? 0 : angle - (angle > 0 ? step : -step)
        return angle != 0
    }

    /// Screen coordinates have y downward, so atan2 increases clockwise.
    static func touchAngle(_ point: CGPoint, center: CGPoint, radius: CGFloat) -> Double? {
        let dx = Double(point.x - center.x)
        let dy = Double(point.y - center.y)
        guard hypot(dx, dy) >= Double(radius) * centerFraction, radius > 0 else { return nil }
        return atan2(dy, dx) * 180 / .pi
    }

    /// Smallest signed difference, in (-180, 180].
    static func wrap(_ degrees: Double) -> Double {
        var value = degrees.truncatingRemainder(dividingBy: 360)
        if value <= -180 { value += 360 }
        if value > 180 { value -= 360 }
        return value
    }
}

extension ClosedRange where Bound == Double {
    func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return lowerBound }
        return Swift.min(upperBound, Swift.max(lowerBound, value))
    }
}
