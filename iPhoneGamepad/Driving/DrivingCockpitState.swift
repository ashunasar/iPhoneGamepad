import CoreGraphics
import Foundation

/// Finger ownership and analog state for the cockpit, independent of UIKit so it can be tested.
///
/// Each analog control (wheel, stick, each pedal) is owned by the finger that first touched it;
/// other fingers can never replace, reset, or release it. Action buttons accept any number of
/// fingers, and shared outputs are aggregated by `DrivingActionState`.
///
/// Output mapping (existing Xbox-compatible report, unchanged wire format):
/// steering → left stick X (+1 right), accelerator → right trigger, brake → left trigger,
/// look stick → right stick, actions → their bound buttons or D-pad directions.
struct DrivingCockpitState: Sendable {
    private(set) var profile: DrivingProfile
    private(set) var layout: DrivingLayout
    private(set) var wheel = SteeringWheelTracker()
    private(set) var owners: [Int: DrivingTarget] = [:]
    private var stickOrigins: [Int: CGPoint] = [:]
    private(set) var acceleratorValue = 0.0
    private(set) var brakeValue = 0.0
    private(set) var stickSteering = 0.0
    private(set) var look = CGPoint.zero
    private(set) var motionSteering = 0.0
    private(set) var actions = DrivingActionState()

    static let lookDeadZone: CGFloat = 0.08

    init(profile: DrivingProfile = DrivingTemplate.genericRacing.makeProfile(), bounds: CGRect = .zero) {
        self.profile = profile
        layout = DrivingLayout(bounds: bounds, profile: profile)
        wheel.tuning = profile.wheel
    }

    /// Changing profile or steering source starts from neutral.
    mutating func apply(_ newProfile: DrivingProfile) {
        reset()
        profile = newProfile
        wheel.tuning = newProfile.wheel
        layout = DrivingLayout(bounds: layout.bounds, profile: newProfile)
    }

    mutating func setBounds(_ bounds: CGRect) {
        reset()
        layout = DrivingLayout(bounds: bounds, profile: profile)
    }

    /// Layout editing only; gameplay input is neutral while editing.
    mutating func setLayoutConfiguration(_ configuration: DrivingLayoutConfiguration) {
        reset()
        profile.layout = configuration
        layout = DrivingLayout(bounds: layout.bounds, profile: profile)
    }

    mutating func setMotionSteering(_ value: Double) {
        motionSteering = value.isFinite ? max(-1, min(1, value)) : 0
    }

    var steeringRaw: Double {
        switch profile.steeringSource {
        case .wheel: wheel.normalized
        case .stick: stickSteering
        case .motion: motionSteering
        }
    }

    /// Steering after tuning, -1...1.
    var steeringOutput: Double { profile.steering.shape(steeringRaw) }

    var activeOutputs: Set<ControllerOutput> { actions.outputs(for: profile.actions) }

    /// True while something changes without touch input: wheel return or timed taps.
    var needsTimeUpdates: Bool {
        (profile.steeringSource == .wheel && !wheel.isHeld && wheel.angle != 0) || actions.hasPendingPulses
    }

    func isTouched(_ target: DrivingTarget) -> Bool { owners.values.contains(target) }

    func slot(_ id: UUID) -> DrivingActionSlot? { profile.actions.first { $0.id == id } }

    /// Returns the control this finger now owns, or nil when the touch is ignored.
    @discardableResult
    mutating func begin(_ id: Int, at point: CGPoint, time: Double) -> DrivingTarget? {
        guard owners[id] == nil, let target = layout.target(at: point) else { return nil }
        if target.isAnalog, isTouched(target) { return nil }
        owners[id] = target
        switch target {
        case .wheel:
            wheel.grab(at: point, center: layout.center(of: .wheel), radius: layout.radius(of: .wheel))
        case .steeringStick, .lookStick:
            // Sticks start neutral where the thumb lands.
            stickOrigins[id] = point
        case .brake, .accelerator:
            move(id, to: point)
        case .action(let slotID):
            if let pressed = slot(slotID) { actions.press(pressed, finger: id, at: time) }
        case .calibrate:
            break
        }
        return target
    }

    mutating func move(_ id: Int, to point: CGPoint) {
        guard let target = owners[id] else { return }
        switch target {
        case .wheel:
            wheel.drag(to: point, center: layout.center(of: .wheel), radius: layout.radius(of: .wheel))
        case .steeringStick:
            stickSteering = Double(
                Self.stickVector(
                    from: stickOrigins[id] ?? point, to: point, radius: layout.radius(of: .steeringStick)
                ).x)
        case .lookStick:
            let vector = Self.stickVector(
                from: stickOrigins[id] ?? point, to: point, radius: layout.radius(of: .lookStick))
            look = Self.radialDeadZone(vector, Self.lookDeadZone)
        case .brake:
            brakeValue = profile.brake.value(
                forTravel: PedalTuning.travel(of: point, in: layout.frames[.brake] ?? .zero))
        case .accelerator:
            acceleratorValue = profile.accelerator.value(
                forTravel: PedalTuning.travel(of: point, in: layout.frames[.accelerator] ?? .zero))
        case .action, .calibrate:
            break
        }
    }

    /// A lifted wheel returns to center over time; a cancelled one centers immediately.
    /// Every other control releases immediately.
    mutating func end(_ id: Int, cancelled: Bool) {
        guard let target = owners.removeValue(forKey: id) else { return }
        stickOrigins.removeValue(forKey: id)
        switch target {
        case .wheel: cancelled ? wheel.neutralize() : wheel.release()
        case .steeringStick: stickSteering = 0
        case .lookStick: look = .zero
        case .brake: brakeValue = 0
        case .accelerator: acceleratorValue = 0
        case .action: actions.release(finger: id)
        case .calibrate: break
        }
    }

    /// Advances wheel return and tap timing. Returns true while further updates are needed.
    @discardableResult
    mutating func advance(to time: Double, elapsed: Double) -> Bool {
        if profile.steeringSource == .wheel { wheel.advance(by: elapsed) }
        actions.advance(to: time)
        return needsTimeUpdates
    }

    /// Leaving gameplay, changing mode, profile, source or layout, or a connection change.
    /// Latched buttons are released too, so nothing stays pressed on the host.
    mutating func reset() {
        owners.removeAll()
        stickOrigins.removeAll()
        wheel.neutralize()
        acceleratorValue = 0
        brakeValue = 0
        stickSteering = 0
        look = .zero
        motionSteering = 0
        actions.reset()
    }

    var report: GamepadReport {
        var report = GamepadReport.zero
        report.leftXValue = GamepadReport.axisValue(steeringOutput)
        report.rightXValue = GamepadReport.axisValue(Double(look.x))
        report.rightYValue = GamepadReport.axisValue(Double(look.y))
        report.rightTriggerValue = GamepadReport.triggerValue(acceleratorValue)
        report.leftTriggerValue = GamepadReport.triggerValue(brakeValue)
        ControllerOutput.apply(activeOutputs, to: &report)
        return report
    }

    static func stickVector(from origin: CGPoint, to point: CGPoint, radius: CGFloat) -> CGPoint {
        let travel = max(1, radius * 0.7)
        let x = (point.x - origin.x) / travel
        let y = (point.y - origin.y) / travel
        let magnitude = max(1, hypot(x, y))
        return CGPoint(x: x / magnitude, y: y / magnitude)
    }

    static func radialDeadZone(_ vector: CGPoint, _ zone: CGFloat) -> CGPoint {
        let magnitude = hypot(vector.x, vector.y)
        guard magnitude > zone, magnitude > 0 else { return .zero }
        let scaled = min(1, (magnitude - zone) / (1 - zone))
        return CGPoint(x: vector.x / magnitude * scaled, y: vector.y / magnitude * scaled)
    }
}
