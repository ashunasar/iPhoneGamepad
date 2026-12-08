import Foundation

/// The two supported interface orientations. Motion steering is defined relative to the screen
/// as the player sees it, so each orientation needs its own device-to-screen transform.
enum MotionOrientation: String, Sendable, Equatable {
    case landscapeLeft, landscapeRight
}

struct MotionTuning: Codable, Equatable, Sendable {
    static let travelRange = 10.0...90.0
    static let smoothingRange = 0.0...0.25

    /// Rotation away from the calibrated neutral, in degrees, that produces full steering output.
    /// Independent of the on-screen wheel's rotation range.
    var travelDegrees = 35.0
    /// Low-pass time constant in seconds. 0 disables smoothing; larger values reduce jitter but add lag.
    var smoothing = 0.045
}

/// One Core Motion device-motion sample. Gravity is Core Motion's fused estimate (accelerometer
/// plus gyroscope), in device coordinates and units of g, so it does not drift like an integrated rate.
struct MotionSample: Sendable, Equatable {
    var gravityX: Double
    var gravityY: Double
    var gravityZ: Double
    var timestamp: Double
}

/// Converts device-motion gravity into a steering value (-1...1, before `SteeringTuning`).
///
/// Steering is the phone's rotation in the plane of the screen, like turning a wheel, measured from
/// an explicit neutral calibration. Tilting the phone back toward the player does not steer, so any
/// comfortable holding angle works. When the phone is too flat to measure that rotation, output is neutral.
///
/// Safety policy: output is neutral until calibrated. After an interruption (sampling restart, gap
/// in samples, leaving gameplay, reconnecting) steering stays neutral until the phone is back near
/// the calibrated center, then resumes from there without a jump. An orientation change discards
/// the calibration.
struct MotionSteeringProcessor: Sendable, Equatable {
    enum Status: Equatable, Sendable {
        case needsCalibration, rearming, active, unreliable, unavailable
    }

    /// In-plane gravity below this (in g) means the phone is within about 20° of flat.
    static let minimumPlanarGravity = 0.35
    /// Raw steering magnitude within which an interrupted processor re-arms.
    static let rearmWindow = 0.08
    /// A longer gap between samples counts as an interruption.
    static let maximumGap = 0.25

    var tuning = MotionTuning()
    private(set) var status: Status = .needsCalibration
    private(set) var output = 0.0
    private(set) var reference: Double?
    private(set) var referenceOrientation: MotionOrientation?
    private(set) var latestAngle: Double?
    private var latestOrientation: MotionOrientation?
    private var lastTimestamp: Double?

    /// Clockwise rotation of the screen relative to gravity, in degrees (0 when held upright).
    /// UIInterfaceOrientation.landscapeRight has the device top on the player's left, so screen-right
    /// is device -Y and screen-up is device +X. landscapeLeft is the opposite.
    static func screenAngle(_ sample: MotionSample, orientation: MotionOrientation) -> Double? {
        let right: Double
        let up: Double
        switch orientation {
        case .landscapeRight:
            right = -sample.gravityY
            up = sample.gravityX
        case .landscapeLeft:
            right = sample.gravityY
            up = -sample.gravityX
        }
        guard right.isFinite, up.isFinite, hypot(right, up) >= minimumPlanarGravity else { return nil }
        return atan2(right, -up) * 180 / .pi
    }

    @discardableResult
    mutating func process(_ sample: MotionSample, orientation: MotionOrientation) -> Double {
        guard status != .unavailable else { return 0 }
        let previousTimestamp = lastTimestamp
        lastTimestamp = sample.timestamp
        if let previous = latestOrientation, previous != orientation { requireCalibration() }
        latestOrientation = orientation

        guard let angle = Self.screenAngle(sample, orientation: orientation) else {
            latestAngle = nil
            if status == .active || status == .rearming { status = .unreliable }
            output = 0
            return 0
        }
        latestAngle = angle
        guard let reference, referenceOrientation == orientation else {
            status = .needsCalibration
            output = 0
            return 0
        }
        let travel = MotionTuning.travelRange.clamp(tuning.travelDegrees)
        let raw = max(-1, min(1, SteeringWheelTracker.wrap(angle - reference) / travel))

        if status == .unreliable { status = .rearming }
        if status == .active, let previousTimestamp, sample.timestamp - previousTimestamp > Self.maximumGap {
            status = .rearming
        }
        switch status {
        case .rearming:
            guard abs(raw) <= Self.rearmWindow else {
                output = 0
                return 0
            }
            status = .active
            output = raw
        case .active:
            let tau = MotionTuning.smoothingRange.clamp(tuning.smoothing)
            let elapsed = previousTimestamp.map { sample.timestamp - $0 } ?? 0
            if tau <= 0 {
                output = raw
            } else if elapsed > 0 {
                // Exponential smoothing scaled by real elapsed time, so the response does not
                // depend on the sample rate.
                output += (1 - exp(-elapsed / tau)) * (raw - output)
            }
        case .needsCalibration, .unreliable, .unavailable:
            output = 0
        }
        return output
    }

    /// Records the current hold as neutral. Fails without a fresh, reliable sample.
    @discardableResult
    mutating func calibrate() -> Bool {
        guard status != .unavailable, let latestAngle, let latestOrientation else { return false }
        reference = latestAngle
        referenceOrientation = latestOrientation
        status = .active
        output = 0
        return true
    }

    /// Neutral now; resume only after returning near the calibrated center.
    mutating func interrupt() {
        output = 0
        lastTimestamp = nil
        latestAngle = nil
        guard status != .unavailable else { return }
        status = reference == nil ? .needsCalibration : .rearming
    }

    mutating func requireCalibration() {
        reference = nil
        referenceOrientation = nil
        output = 0
        if status != .unavailable { status = .needsCalibration }
    }

    mutating func markUnavailable() {
        requireCalibration()
        latestAngle = nil
        status = .unavailable
    }
}
