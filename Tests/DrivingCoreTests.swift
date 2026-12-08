import CoreGraphics
import Foundation

@main
enum DrivingCoreTests {
    static func main() {
        reportResolution()
        steeringShape()
        wheelTracking()
        pedalResponse()
        motionSteering()
        actionsAndBindings()
        cockpitOwnership()
        cockpitLayouts()
        profilePersistence()
        reportBuffering()
        print(
            "PASS: full-resolution report encoding, independent triggers, steering shaping, wheel wrapping/multi-turn/return, pedal curves, motion transforms/calibration/re-arm, action aggregation and taps, multi-touch ownership, cockpit layouts, profile persistence/migration, and edge- and peak-preserving buffering"
        )
    }

    static func reportResolution() {
        // The widened report must encode every 8-bit value exactly as the original encoder did.
        for value in -128...127 {
            let axis = Int8(value)
            let legacy = Int(max(-127, axis)) * 32767 / 127 + 32768
            let data = Array(GamepadReport(leftX: axis).data)
            precondition(Int(data[0]) | Int(data[1]) << 8 == legacy, "Axis \(value) changed on the wire")
            precondition(GamepadReport(leftX: axis).leftX == max(-127, axis), "8-bit axis round trip \(value)")
        }
        for value in 0...255 {
            let trigger = UInt8(value)
            let data = Array(GamepadReport(rightTrigger: trigger).data)
            precondition(Int(data[10]) | Int(data[11]) << 8 == value * 1023 / 255)
            precondition(GamepadReport(rightTrigger: trigger).rightTrigger == trigger, "Trigger round trip \(value)")
        }
        var report = GamepadReport.zero
        report.leftXValue = GamepadReport.axisValue(-1)
        precondition(Array(report.data.prefix(2)) == [1, 0], "Full left is the minimum wire value")
        report.leftXValue = GamepadReport.axisValue(1)
        precondition(Array(report.data.prefix(2)) == [255, 255], "Full right is the maximum wire value")
        report.leftXValue = GamepadReport.axisValue(0)
        precondition(Array(report.data.prefix(2)) == [0, 128], "Neutral is 32768")
        precondition(GamepadReport.axisValue(.nan) == 0 && GamepadReport.axisValue(5) == 32767)
        precondition(GamepadReport.axisValue(0.001) != 0, "Full resolution keeps steps finer than 1/127")

        // Independent triggers: brake on LT, accelerator on RT, either alone or both together.
        report = .zero
        report.leftTriggerValue = GamepadReport.triggerValue(0.25)
        let brakeOnly = Array(report.data)
        precondition(brakeOnly[8] | brakeOnly[9] != 0 && brakeOnly[10] == 0 && brakeOnly[11] == 0)
        report.rightTriggerValue = GamepadReport.triggerValue(1)
        let both = Array(report.data)
        precondition(Int(both[8]) | Int(both[9]) << 8 == 256, "LT keeps 0.25 * 1023 rounded")
        precondition(Int(both[10]) | Int(both[11]) << 8 == 1023, "RT reaches the 10-bit maximum")
        precondition(GamepadReport.triggerValue(-1) == 0 && GamepadReport.triggerValue(.infinity) == 0)
    }

    static func steeringShape() {
        let linear = SteeringTuning(sensitivity: 1, deadZone: 0, linearity: 1)
        precondition(linear.shape(1) == 1 && linear.shape(-1) == -1 && linear.shape(0) == 0)
        precondition(linear.shape(3) == 1 && linear.shape(-3) == -1 && linear.shape(.nan) == 0, "Clamped")
        precondition(abs(linear.shape(0.4) - 0.4) < 1e-9)

        let tuned = SteeringTuning(sensitivity: 1, deadZone: 0.1, linearity: 1)
        precondition(tuned.shape(0.1) == 0 && tuned.shape(-0.05) == 0, "Inside the dead zone")
        precondition(tuned.shape(0.1001) > 0 && tuned.shape(0.1001) < 0.001, "Dead zone edge is continuous")
        precondition(tuned.shape(1) == 1, "Dead zone keeps full lock reachable")

        let fine = SteeringTuning(sensitivity: 1, deadZone: 0, linearity: 2)
        precondition(abs(fine.shape(0.5) - 0.25) < 1e-9 && fine.shape(1) == 1, "Curve keeps endpoints")
        let fast = SteeringTuning(sensitivity: 2, deadZone: 0, linearity: 1)
        precondition(fast.shape(0.5) == 1 && fast.shape(0.25) == 0.5, "Sensitivity is a gain with saturation")
        let limited = SteeringTuning(sensitivity: 0.5, deadZone: 0, linearity: 1)
        precondition(limited.shape(1) == 0.5, "Sensitivity below 1 limits maximum output")

        var inverted = linear
        inverted.inverted = true
        precondition(inverted.shape(0.3) == -0.3)

        for tuning in [linear, tuned, fine, fast, SteeringTuning()] {
            var previous = -2.0
            for step in -100...100 {
                let value = tuning.shape(Double(step) / 100)
                precondition(value >= previous && abs(value) <= 1, "Steering must be monotonic and bounded")
                precondition(abs(value + tuning.shape(-Double(step) / 100)) < 1e-12, "Steering must be symmetric")
                previous = value
            }
        }
    }

    static func wheelTracking() {
        let center = CGPoint(x: 200, y: 200)
        let radius: CGFloat = 100
        func point(_ degrees: Double, _ distance: CGFloat = 80) -> CGPoint {
            let r = degrees * .pi / 180
            return CGPoint(x: center.x + cos(r) * distance, y: center.y + sin(r) * distance)
        }
        precondition(SteeringWheelTracker.wrap(190) == -170 && SteeringWheelTracker.wrap(-190) == 170)
        precondition(SteeringWheelTracker.wrap(180) == 180 && SteeringWheelTracker.wrap(720) == 0)

        var wheel = SteeringWheelTracker()
        wheel.grab(at: point(-60), center: center, radius: radius)
        precondition(wheel.angle == 0, "Touching anywhere on the wheel must not jump it")
        for degrees in stride(from: -60.0, through: 30, by: 5) {
            wheel.drag(to: point(degrees), center: center, radius: radius)
        }
        precondition(abs(wheel.angle - 90) < 1e-9, "Clockwise drag steers right")
        precondition(abs(wheel.normalized - 90.0 / 270) < 1e-9, "540° range means ±270°")

        // Crossing the ±180° boundary on screen (finger at the left edge) must not flip the wheel.
        wheel.neutralize()
        wheel.grab(at: point(170), center: center, radius: radius)
        for degrees in stride(from: 170.0, through: 200, by: 2) {
            wheel.drag(to: point(degrees), center: center, radius: radius)
        }
        precondition(abs(wheel.angle - 30) < 1e-9, "Angle wrapping: \(wheel.angle)")

        // Multi-turn: 900° range allows ±450°, reached by more than one full revolution.
        wheel.neutralize()
        wheel.tuning.rotationDegrees = 900
        wheel.grab(at: point(0), center: center, radius: radius)
        for degrees in stride(from: 0.0, through: 500, by: 10) {
            wheel.drag(to: point(degrees), center: center, radius: radius)
        }
        precondition(wheel.angle == 450 && wheel.normalized == 1, "Clamped at lock: \(wheel.angle)")
        wheel.drag(to: point(490), center: center, radius: radius)
        precondition(wheel.angle == 440, "Reversing at lock responds immediately without wind-up")

        // The unstable center region re-anchors rather than applying a 180° jump.
        wheel.neutralize()
        wheel.tuning.rotationDegrees = 540
        wheel.grab(at: point(0), center: center, radius: radius)
        wheel.drag(to: point(20), center: center, radius: radius)
        wheel.drag(to: point(20, 5), center: center, radius: radius)
        wheel.drag(to: point(200), center: center, radius: radius)
        precondition(abs(wheel.angle - 20) < 1e-9, "Passing through center must not jump: \(wheel.angle)")
        wheel.release()
        wheel.grab(at: center, center: center, radius: radius)
        wheel.drag(to: point(90), center: center, radius: radius)
        precondition(abs(wheel.angle - 20) < 1e-9, "Grabbing at the hub must not jump")

        // Return to center: 270° at 1200°/s takes 0.225 s; it never overshoots.
        wheel.neutralize()
        wheel.grab(at: point(0), center: center, radius: radius)
        for degrees in stride(from: 0.0, through: 290, by: 10) {
            wheel.drag(to: point(degrees), center: center, radius: radius)
        }
        precondition(wheel.angle == 270)
        precondition(!wheel.advance(by: 0.1) || wheel.angle == 270, "A held wheel does not return")
        precondition(wheel.angle == 270)
        wheel.release()
        precondition(wheel.advance(by: 0.1) && abs(wheel.angle - 150) < 1e-9)
        precondition(wheel.advance(by: 0.1) && abs(wheel.angle - 30) < 1e-9)
        precondition(!wheel.advance(by: 0.1) && wheel.angle == 0, "No overshoot past center")
        wheel.grab(at: point(0), center: center, radius: radius)
        wheel.drag(to: point(-45), center: center, radius: radius)
        wheel.release()
        wheel.advance(by: 0.01)
        precondition(abs(wheel.angle + 33) < 1e-9, "Return works from the left as well")
        wheel.neutralize()
        precondition(wheel.angle == 0 && !wheel.isHeld, "Cancellation centers immediately")
    }

    static func pedalResponse() {
        let pedal = PedalTuning()
        precondition(pedal.value(forTravel: 0) == 0 && pedal.value(forTravel: 1) == 1)
        precondition(pedal.value(forTravel: 0.08) == 0, "Resting at the bottom sends nothing")
        precondition(pedal.value(forTravel: 0.88) == 1, "Top zone holds full value")
        precondition(
            pedal.value(forTravel: -1) == 0 && pedal.value(forTravel: 4) == 1 && pedal.value(forTravel: .nan) == 0)
        for tuning in [
            pedal, PedalTuning(sensitivity: 1.5, curve: 2), PedalTuning(sensitivity: 0.7, curve: 0.6),
            PedalTuning(sensitivity: 1, curve: 1, minimumTravel: 0, maximumZone: 0),
        ] {
            var previous = 0.0
            for step in 0...200 {
                let value = tuning.value(forTravel: Double(step) / 200)
                precondition(value >= previous && value >= 0 && value <= 1, "Pedals must be monotonic and bounded")
                previous = value
            }
        }
        let linear = PedalTuning(sensitivity: 1, curve: 1, minimumTravel: 0, maximumZone: 0)
        precondition(abs(linear.value(forTravel: 0.5) - 0.5) < 1e-9)
        let progressive = PedalTuning(sensitivity: 1, curve: 2, minimumTravel: 0, maximumZone: 0)
        precondition(abs(progressive.value(forTravel: 0.5) - 0.25) < 1e-9, "Curve softens light pressure")
        precondition(PedalTuning(sensitivity: 0.6).value(forTravel: 1) == 0.6, "Low sensitivity caps output")

        let frame = CGRect(x: 0, y: 100, width: 80, height: 200)
        precondition(PedalTuning.travel(of: CGPoint(x: 40, y: 300), in: frame) == 0, "Bottom edge is no travel")
        precondition(PedalTuning.travel(of: CGPoint(x: 40, y: 100), in: frame) == 1, "Top edge is full travel")
        precondition(PedalTuning.travel(of: CGPoint(x: 40, y: 200), in: frame) == 0.5)
        precondition(PedalTuning.travel(of: CGPoint(x: 400, y: -50), in: frame) == 1, "Outside the frame clamps")
    }

    // MARK: Motion steering

    /// A phone turned `rotation` degrees clockwise (like a wheel) and tilted back `tilt` degrees.
    static func motionSample(
        _ rotation: Double, tilt: Double = 0, _ orientation: MotionOrientation, t: Double
    ) -> MotionSample {
        let r = rotation * .pi / 180
        let planar = cos(tilt * .pi / 180)
        let right = sin(r) * planar
        let up = -cos(r) * planar
        let z = -sin(tilt * .pi / 180)
        switch orientation {
        case .landscapeRight: return MotionSample(gravityX: up, gravityY: -right, gravityZ: z, timestamp: t)
        case .landscapeLeft: return MotionSample(gravityX: -up, gravityY: right, gravityZ: z, timestamp: t)
        }
    }

    static func motionSteering() {
        for orientation in [MotionOrientation.landscapeLeft, .landscapeRight] {
            for rotation in [-45.0, 0, 30, 90] {
                let angle = MotionSteeringProcessor.screenAngle(
                    motionSample(rotation, orientation, t: 0), orientation: orientation)!
                precondition(abs(angle - rotation) < 1e-9, "Transform \(orientation) \(rotation): \(angle)")
            }
            let tilted = MotionSteeringProcessor.screenAngle(
                motionSample(20, tilt: 60, orientation, t: 0), orientation: orientation)!
            precondition(abs(tilted - 20) < 1e-9, "Tilting back toward the player must not steer")
            precondition(
                MotionSteeringProcessor.screenAngle(motionSample(20, tilt: 75, orientation, t: 0), orientation: orientation)
                    == nil, "A nearly flat phone cannot be measured")
        }

        var processor = MotionSteeringProcessor()
        processor.tuning = MotionTuning(travelDegrees: 35, smoothing: 0)
        precondition(!processor.calibrate(), "Calibration needs a fresh sample")
        precondition(processor.process(motionSample(10, .landscapeRight, t: 0), orientation: .landscapeRight) == 0)
        precondition(processor.status == .needsCalibration, "No output before an explicit neutral")
        // Neutral at a comfortable 10° offset.
        precondition(processor.calibrate() && processor.status == .active && processor.output == 0)
        let half = processor.process(motionSample(27.5, .landscapeRight, t: 1.0 / 60), orientation: .landscapeRight)
        precondition(abs(half - 0.5) < 1e-9, "Travel is measured from the calibrated neutral: \(half)")
        precondition(processor.process(motionSample(90, .landscapeRight, t: 2.0 / 60), orientation: .landscapeRight) == 1)
        precondition(processor.process(motionSample(-40, .landscapeRight, t: 3.0 / 60), orientation: .landscapeRight) == -1)

        // Filtering depends on elapsed time, not sample rate.
        func settle(rate: Double) -> Double {
            var filter = MotionSteeringProcessor()
            filter.tuning = MotionTuning(travelDegrees: 35, smoothing: 0.05)
            filter.process(motionSample(0, .landscapeLeft, t: 0), orientation: .landscapeLeft)
            precondition(filter.calibrate())
            var t = 0.0
            var previous = 0.0
            while t < 0.1 - 1e-9 {
                t += 1 / rate
                let value = filter.process(motionSample(17.5, .landscapeLeft, t: t), orientation: .landscapeLeft)
                precondition(value > previous && value < 0.5, "Smoothing approaches the target monotonically")
                previous = value
            }
            return filter.output
        }
        let expected = 0.5 * (1 - exp(-2.0))
        precondition(abs(settle(rate: 60) - expected) < 1e-6 && abs(settle(rate: 120) - expected) < 1e-6)

        // Interruption: neutral at once, re-arm only near center, and no jump on resuming.
        processor.tuning.smoothing = 0.05
        processor.interrupt()
        precondition(processor.output == 0 && processor.status == .rearming)
        precondition(processor.process(motionSample(27.5, .landscapeRight, t: 5), orientation: .landscapeRight) == 0)
        precondition(processor.status == .rearming, "Stale steering is not restored")
        let resumed = processor.process(motionSample(11.75, .landscapeRight, t: 5.02), orientation: .landscapeRight)
        precondition(processor.status == .active && abs(resumed - 0.05) < 1e-9, "Resumes from the current position")
        // A long gap in samples is an interruption too.
        precondition(processor.process(motionSample(27.5, .landscapeRight, t: 6), orientation: .landscapeRight) == 0)
        precondition(processor.status == .rearming)
        _ = processor.process(motionSample(10, .landscapeRight, t: 6.02), orientation: .landscapeRight)
        precondition(processor.status == .active)

        // Too flat: neutral, then re-arm through center.
        precondition(
            processor.process(motionSample(10, tilt: 80, .landscapeRight, t: 6.04), orientation: .landscapeRight) == 0)
        precondition(processor.status == .unreliable)
        precondition(processor.process(motionSample(27.5, .landscapeRight, t: 6.06), orientation: .landscapeRight) == 0)
        precondition(processor.status == .rearming)

        // Orientation change discards the calibration.
        precondition(processor.process(motionSample(10, .landscapeLeft, t: 6.08), orientation: .landscapeLeft) == 0)
        precondition(processor.status == .needsCalibration && processor.reference == nil)
        precondition(processor.calibrate() && processor.referenceOrientation == .landscapeLeft)

        processor.markUnavailable()
        precondition(processor.status == .unavailable && !processor.calibrate())
        precondition(processor.process(motionSample(30, .landscapeLeft, t: 7), orientation: .landscapeLeft) == 0)
    }

    // MARK: Actions

    static func actionsAndBindings() {
        let horn = DrivingActionSlot(action: .horn, output: .leftStickClick, behavior: .hold)
        let alias = DrivingActionSlot(action: .custom, customName: "Alt horn", output: .leftStickClick, behavior: .hold)
        var state = DrivingActionState()
        state.press(horn, finger: 1, at: 0)
        state.press(alias, finger: 2, at: 0)
        precondition(state.outputs(for: [horn, alias]) == [.leftStickClick])
        state.release(finger: 1)
        precondition(
            state.outputs(for: [horn, alias]) == [.leftStickClick], "A shared output stays held by its other owner")
        state.release(finger: 2)
        precondition(state.outputs(for: [horn, alias]).isEmpty)

        // Tap: a fixed press independent of how long the finger stays.
        let gear = DrivingActionSlot(action: .gearUp, output: .rightBumper, behavior: .tap)
        state.press(gear, finger: 3, at: 10)
        state.release(finger: 3)
        precondition(state.isEngaged(gear.id) && state.hasPendingPulses)
        state.advance(to: 10.05)
        precondition(state.isEngaged(gear.id), "A quick lift does not cut the tap short")
        state.advance(to: 10.11)
        precondition(!state.isEngaged(gear.id) && state.hasPendingPulses, "Release gap before the next tap")
        precondition(!state.advance(to: 10.2) && !state.hasPendingPulses)

        // Rapid taps reach the game as separate presses.
        state.press(gear, finger: 4, at: 20)
        state.release(finger: 4)
        state.press(gear, finger: 5, at: 20.02)
        state.release(finger: 5)
        var presses = 0
        var wasEngaged = false
        for step in 0...40 {
            state.advance(to: 20 + Double(step) * 0.01)
            let engaged = state.isEngaged(gear.id)
            if engaged && !wasEngaged { presses += 1 }
            wasEngaged = engaged
        }
        precondition(presses == 2 && !state.hasPendingPulses, "Two taps produce two presses: \(presses)")

        // Toggle latches the controller button until tapped again; reset clears it.
        let handbrake = DrivingActionSlot(action: .handbrake, output: .a, behavior: .toggle)
        state.press(handbrake, finger: 6, at: 30)
        state.release(finger: 6)
        precondition(state.isLatched(handbrake.id) && state.outputs(for: [handbrake]) == [.a])
        state.press(handbrake, finger: 7, at: 31)
        state.release(finger: 7)
        precondition(!state.isLatched(handbrake.id) && state.outputs(for: [handbrake]).isEmpty)
        state.press(handbrake, finger: 8, at: 32)
        state.reset()
        precondition(state.outputs(for: [handbrake]).isEmpty, "Reset releases latched buttons")

        let unbound = DrivingActionSlot(action: .reverse, output: .unbound, behavior: .hold)
        state.press(unbound, finger: 9, at: 40)
        precondition(state.outputs(for: [unbound]).isEmpty, "Unbound actions send nothing")
        state.reset()

        // The D-pad is one hat: adjacent directions combine, opposites cancel.
        func hat(_ outputs: Set<ControllerOutput>) -> UInt8 {
            var report = GamepadReport.zero
            ControllerOutput.apply(outputs, to: &report)
            return report.hat
        }
        precondition(hat([]) == 8 && hat([.dpadUp]) == 0 && hat([.dpadUp, .dpadRight]) == 1)
        precondition(hat([.dpadDown, .dpadLeft]) == 5 && hat([.dpadLeft, .dpadRight]) == 8)
        precondition(hat([.dpadUp, .dpadLeft, .dpadRight]) == 0)

        // Bound buttons reach the existing Xbox wire bits.
        var report = GamepadReport.zero
        ControllerOutput.apply([.a, .menu, .leftStickClick], to: &report)
        let bytes = Array(report.data)
        precondition(bytes[13] == 0x01 && bytes[14] == 0x28, "A bit 0, Menu bit 11, LS bit 13")

        let issues = DrivingBindingValidator.issues(for: [
            horn, alias, unbound, DrivingActionSlot(action: .pause, output: .guide, behavior: .tap),
            DrivingActionSlot(action: .leftIndicator, output: .dpadLeft, behavior: .tap),
            DrivingActionSlot(action: .rightIndicator, output: .dpadRight, behavior: .tap),
        ])
        precondition(issues.contains { $0.severity == .warning && $0.message.contains("LS click") }, "Shared output")
        precondition(issues.contains { $0.severity == .note && $0.message.contains("Reverse is unbound") })
        precondition(issues.contains { $0.severity == .warning && $0.message.contains("Guide") })
        precondition(issues.contains { $0.message.contains("Opposite D-pad") })
        precondition(DrivingBindingValidator.issues(for: [gear]).isEmpty)
    }

    // MARK: Cockpit ownership

    static func cockpitOwnership() {
        var profile = DrivingTemplate.genericRacing.makeProfile()
        profile.steeringSource = .wheel
        profile.steering = SteeringTuning(sensitivity: 1, deadZone: 0, linearity: 1)
        var cockpit = DrivingCockpitState(profile: profile, bounds: CGRect(x: 12, y: 10, width: 710, height: 352))
        let layout = cockpit.layout
        let wheel = layout.center(of: .wheel)
        let r = layout.radius(of: .wheel)
        let brake = layout.frames[.brake]!
        let throttle = layout.frames[.accelerator]!
        func top(_ frame: CGRect) -> CGPoint { CGPoint(x: frame.midX, y: frame.minY + 2) }
        func mid(_ frame: CGRect) -> CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
        func action(_ kind: DrivingAction) -> DrivingActionSlot { profile.actions.first(where: { $0.action == kind })! }
        let handbrake = action(.handbrake)
        let gearUp = action(.gearUp)
        let handbrakeFrame = layout.frames[.action(handbrake.id)]!
        var time = 100.0

        // Three fingers: wheel, accelerator, and brake together.
        precondition(cockpit.begin(1, at: CGPoint(x: wheel.x, y: wheel.y - r * 0.8), time: time) == .wheel)
        precondition(cockpit.begin(2, at: top(throttle), time: time) == .accelerator)
        precondition(cockpit.begin(3, at: mid(brake), time: time) == .brake)
        precondition(cockpit.report.leftXValue == 0, "Grabbing the wheel does not steer")
        cockpit.move(1, to: CGPoint(x: wheel.x + r * 0.8, y: wheel.y))
        let report = cockpit.report
        precondition(report.leftXValue > 0 && report.rightTriggerValue == 1023 && report.leftTriggerValue > 0)
        precondition(abs(cockpit.steeringOutput - 90.0 / 270) < 1e-9)

        // Other fingers cannot take over analog controls.
        precondition(cockpit.begin(4, at: mid(throttle), time: time) == nil)
        precondition(cockpit.begin(5, at: CGPoint(x: wheel.x - r * 0.8, y: wheel.y), time: time) == nil)
        precondition(cockpit.begin(1, at: mid(brake), time: time) == nil)
        cockpit.move(4, to: CGPoint(x: throttle.midX, y: throttle.maxY))
        cockpit.end(4, cancelled: true)
        precondition(cockpit.report.rightTriggerValue == 1023, "Ignored fingers do not move or release controls")

        // A held action and a shared output alongside pedals and steering.
        precondition(cockpit.begin(6, at: mid(handbrakeFrame), time: time) == .action(handbrake.id))
        precondition(cockpit.begin(7, at: mid(handbrakeFrame), time: time) == .action(handbrake.id))
        precondition(cockpit.report.buttons & 1 != 0 && cockpit.report.rightTriggerValue == 1023)
        cockpit.end(6, cancelled: false)
        precondition(cockpit.report.buttons & 1 != 0, "Releasing one finger keeps a shared button held")
        cockpit.end(7, cancelled: false)
        precondition(cockpit.report.buttons & 1 == 0)

        // A tap is a timed press that does not steal or disturb the pedals.
        precondition(cockpit.begin(8, at: mid(layout.frames[.action(gearUp.id)]!), time: time) == .action(gearUp.id))
        cockpit.end(8, cancelled: false)
        precondition(cockpit.report.buttons & (1 << 5) != 0 && cockpit.needsTimeUpdates)
        time += 0.2
        cockpit.advance(to: time, elapsed: 0.2)
        precondition(cockpit.report.buttons == 0 && cockpit.report.rightTriggerValue == 1023)

        // Lifting the accelerator releases only the accelerator, immediately.
        cockpit.end(2, cancelled: false)
        precondition(cockpit.report.rightTriggerValue == 0 && cockpit.report.leftTriggerValue > 0)
        precondition(cockpit.report.leftXValue > 0, "Steering is unaffected by a pedal lift")
        cockpit.move(3, to: CGPoint(x: brake.midX - 300, y: brake.maxY + 50))
        precondition(cockpit.report.leftTriggerValue == 0, "Brake follows its owner outside the pedal")
        cockpit.move(3, to: top(brake))
        precondition(cockpit.report.leftTriggerValue == 1023)
        cockpit.end(3, cancelled: true)
        precondition(cockpit.report.leftTriggerValue == 0, "Cancellation releases the brake")

        // Normal wheel lift returns over time; cancellation centers immediately.
        cockpit.end(1, cancelled: false)
        precondition(cockpit.needsTimeUpdates && cockpit.report.leftXValue > 0)
        var frames = 0
        repeat {
            time += 1.0 / 60
            frames += 1
        } while cockpit.advance(to: time, elapsed: 1.0 / 60) && frames < 600
        precondition(cockpit.report == .zero && !cockpit.needsTimeUpdates)
        _ = cockpit.begin(1, at: CGPoint(x: wheel.x, y: wheel.y - r * 0.8), time: time)
        cockpit.move(1, to: CGPoint(x: wheel.x + r * 0.8, y: wheel.y))
        cockpit.end(1, cancelled: true)
        precondition(cockpit.report == .zero && !cockpit.needsTimeUpdates, "Cancelled wheel centers at once")

        // Reset neutralizes everything; old fingers cannot revive input.
        _ = cockpit.begin(1, at: CGPoint(x: wheel.x, y: wheel.y - r * 0.8), time: time)
        _ = cockpit.begin(2, at: top(throttle), time: time)
        cockpit.move(1, to: CGPoint(x: wheel.x + r * 0.8, y: wheel.y))
        cockpit.reset()
        precondition(cockpit.report == .zero && cockpit.owners.isEmpty)
        cockpit.move(2, to: top(throttle))
        cockpit.move(1, to: CGPoint(x: wheel.x, y: wheel.y + r * 0.8))
        precondition(cockpit.report == .zero, "Fresh touches are required after a reset")

        // Motion source: external steering value, shaped, cleared by reset and profile changes.
        var motionProfile = profile
        motionProfile.steeringSource = .motion
        cockpit.apply(motionProfile)
        precondition(cockpit.layout.frames[.calibrate] != nil && cockpit.layout.frames[.wheel] == nil)
        cockpit.setMotionSteering(0.5)
        precondition(abs(cockpit.steeringOutput - 0.5) < 1e-9 && cockpit.report.leftXValue > 0)
        cockpit.apply(profile)
        precondition(cockpit.report == .zero, "Switching steering source starts neutral")

        // Stick source and look stick.
        var stickProfile = profile
        stickProfile.steeringSource = .stick
        stickProfile.lookStick = true
        cockpit.apply(stickProfile)
        let stick = cockpit.layout.frames[.steeringStick]!
        let look = cockpit.layout.frames[.lookStick]!
        precondition(cockpit.begin(1, at: CGPoint(x: stick.midX + 10, y: stick.midY), time: time) == .steeringStick)
        precondition(cockpit.report.leftXValue == 0, "A stick starts neutral where the thumb lands")
        cockpit.move(1, to: CGPoint(x: stick.midX + 10 + stick.width, y: stick.midY))
        precondition(cockpit.steeringOutput == 1)
        precondition(cockpit.begin(2, at: mid(look), time: time) == .lookStick)
        cockpit.move(2, to: CGPoint(x: look.midX, y: look.midY - look.width))
        precondition(cockpit.report.rightYValue == -32767 && cockpit.report.leftXValue == 32767)
        cockpit.end(1, cancelled: false)
        cockpit.end(2, cancelled: false)
        precondition(cockpit.report == .zero, "Sticks release immediately")
    }

    // MARK: Layouts

    static func cockpitLayouts() {
        let sizes = [CGSize(width: 643, height: 355), CGSize(width: 710, height: 352), CGSize(width: 784, height: 389)]
        for size in sizes {
            let bounds = CGRect(origin: CGPoint(x: 12, y: 10), size: size)
            let area = DrivingLayout.contentArea(bounds)
            for source in SteeringSource.allCases {
                for leftHanded in [false, true] {
                    for count in [0, 5, 8, 12] {
                        for look in [false, true] {
                            let ids = (0..<count).map { _ in UUID() }
                            let layout = DrivingLayout(
                                bounds: bounds, source: source, actions: ids, lookStick: look,
                                configuration: DrivingLayoutConfiguration(leftHanded: leftHanded))
                            let context = "\(source) left=\(leftHanded) actions=\(count) look=\(look) \(size)"
                            precondition(layout.targets.count == 3 + count + (look ? 1 : 0), context)
                            for target in layout.targets {
                                guard let frame = layout.frames[target] else {
                                    preconditionFailure("Missing \(target) for \(context)")
                                }
                                precondition(area.insetBy(dx: -0.01, dy: -0.01).contains(frame), "Clipped \(target) \(context)")
                                precondition(frame.width >= 44 && frame.height >= 44, "Small \(target) \(context)")
                            }
                            precondition(layout.overlappingTargets.isEmpty, "Overlaps \(layout.overlappingTargets) \(context)")
                            if source == .wheel && !look {
                                precondition(layout.radius(of: .wheel) >= 120, "Wheel too small \(context)")
                            }
                        }
                    }
                }
            }
            // Handedness mirrors the arrangement.
            let right = DrivingLayout(bounds: bounds, source: .motion, actions: [], lookStick: false)
            let left = DrivingLayout(
                bounds: bounds, source: .motion, actions: [], lookStick: false,
                configuration: DrivingLayoutConfiguration(leftHanded: true))
            precondition(right.frames[.accelerator]!.midX > bounds.midX && left.frames[.accelerator]!.midX < bounds.midX)
        }

        let bounds = CGRect(x: 12, y: 10, width: 643, height: 355)
        let area = DrivingLayout.contentArea(bounds)
        var configuration = DrivingLayoutConfiguration()
        configuration.place(.wheel, center: CGPoint(x: -5000, y: 9999), scale: 100, in: bounds)
        configuration.place(.brake, center: CGPoint(x: 300, y: 200), scale: 0.01, in: bounds)
        let placed = DrivingLayout(
            bounds: bounds, source: .wheel, actions: [], lookStick: false, configuration: configuration)
        for target in [DrivingTarget.wheel, .brake] {
            let frame = placed.frames[target]!
            precondition(area.insetBy(dx: -0.01, dy: -0.01).contains(frame) && frame.width >= 44 && frame.height >= 44)
        }
        precondition(placed.frames[.wheel]!.width == placed.frames[.wheel]!.height, "The wheel stays round")

        var crowded = DrivingLayoutConfiguration()
        let defaults = DrivingLayout(bounds: bounds, source: .wheel, actions: [], lookStick: false)
        let brakeCenter = defaults.center(of: .brake)
        crowded.place(.accelerator, center: brakeCenter, scale: 1, in: bounds)
        let overlapping = DrivingLayout(
            bounds: bounds, source: .wheel, actions: [], lookStick: false, configuration: crowded)
        precondition(overlapping.overlappingTargets == [.brake, .accelerator], "Overlaps are detected")

        let id = UUID()
        var buttonOnWheel = DrivingLayoutConfiguration()
        buttonOnWheel.place(.action(id), center: defaults.center(of: .wheel), scale: 1, in: bounds)
        let stacked = DrivingLayout(
            bounds: bounds, source: .wheel, actions: [id], lookStick: false, configuration: buttonOnWheel)
        precondition(stacked.target(at: stacked.center(of: .action(id))) == .action(id), "Smaller control wins")
        precondition(stacked.overlappingTargets.contains(.wheel))
        precondition(
            DrivingLayout(bounds: .zero, source: .wheel, actions: [], lookStick: false).frames.isEmpty,
            "Degenerate bounds produce no controls")
    }

    // MARK: Profiles

    static func profilePersistence() {
        let starter = DrivingProfileArchive.starter
        precondition(starter.profiles.count == DrivingTemplate.allCases.count)
        precondition(Set(starter.profiles.map(\.id)).count == starter.profiles.count)
        precondition(starter.selected.id == starter.profiles[0].id)
        for profile in starter.profiles {
            precondition(profile.validated() == profile, "Starter \(profile.name) is already valid")
            precondition(profile.actions.count <= DrivingProfile.maximumActions && !profile.notes.isEmpty)
            precondition(profile.steeringSource == .motion, "Starters default to the handheld preset")
            precondition(
                DrivingBindingValidator.issues(for: profile.actions).allSatisfy { $0.severity == .note },
                "Starter \(profile.name) has binding conflicts")
        }

        let loaded = DrivingProfileArchive.load(from: starter.encoded())
        precondition(!loaded.recovered && loaded.archive == starter, "Round trip preserves every profile")
        let missing = DrivingProfileArchive.load(from: nil)
        precondition(!missing.recovered && missing.archive.profiles.count == starter.profiles.count)
        let garbage = DrivingProfileArchive.load(from: Data("not json".utf8))
        precondition(garbage.recovered && garbage.archive.profiles.count == starter.profiles.count)
        let empty = DrivingProfileArchive.load(from: Data(#"{"version":1,"profiles":[]}"#.utf8))
        precondition(empty.recovered && !empty.archive.profiles.isEmpty)

        // Older or damaged data: missing fields default, values clamp, bad entries drop, IDs repair.
        let json = """
            {"version": 1, "selectedID": "not-a-uuid", "profiles": [
              {"id": "6F9619FF-8B86-D011-B42D-00C04FC964FF", "name": "  Old  ",
               "steering": {"sensitivity": 99, "deadZone": -1, "linearity": 2, "inverted": true},
               "wheel": {"rotationDegrees": 5, "returnSpeed": 99999},
               "actions": [{"action": "horn", "output": "turbo", "behavior": "hold"},
                           {"action": "gearUp", "output": "rightBumper", "behavior": "tap"}]},
              "garbage",
              {"id": "6F9619FF-8B86-D011-B42D-00C04FC964FF", "name": "Duplicate id"}
            ]}
            """
        let repaired = DrivingProfileArchive.load(from: Data(json.utf8))
        precondition(!repaired.recovered && repaired.archive.profiles.count == 2)
        let old = repaired.archive.profiles[0]
        precondition(old.name == "Old" && old.steering.sensitivity == 2 && old.steering.deadZone == 0)
        precondition(old.steering.inverted && old.wheel.rotationDegrees == 90 && old.wheel.returnSpeed == 3600)
        precondition(old.actions.count == 2 && old.actions[0].output == .unbound, "Unknown outputs become unbound")
        precondition(old.actions[1].output == .rightBumper && old.actions[0].id != old.actions[1].id)
        precondition(old.motion == MotionTuning() && old.accelerator == PedalTuning() && old.steeringSource == .motion)
        precondition(repaired.archive.profiles[1].id != old.id && repaired.archive.profiles[1].name == "Duplicate id")
        precondition(repaired.archive.selectedID == old.id && repaired.archive.version == 1)
        let future = DrivingProfileArchive.load(
            from: Data(#"{"version": 99, "profiles": [{"name": "Future", "newField": 1}]}"#.utf8))
        precondition(!future.recovered && future.archive.profiles.first?.name == "Future")

        // Create, duplicate, rename, delete.
        var archive = DrivingProfileArchive.starter
        var source = archive.profiles[0]
        let firstAction = source.actions[0].id
        source.layout.placements[DrivingTarget.action(firstAction).key] = GamepadLayoutConfiguration.Placement(
            x: 0.5, y: 0.5, scale: 1.2)
        archive.update(source)
        let copyID = archive.duplicate(source.id)!
        let copy = archive.profiles.last!
        precondition(archive.selectedID == copyID && copy.name == "\(source.name) copy")
        precondition(Set(copy.actions.map(\.id)).isDisjoint(with: source.actions.map(\.id)))
        precondition(copy.actions.map(\.output) == source.actions.map(\.output))
        precondition(copy.layout.placements[DrivingTarget.action(copy.actions[0].id).key]?.scale == 1.2)
        precondition(copy.layout.placements[DrivingTarget.action(firstAction).key] == nil)
        precondition(!archive.rename(copyID, to: "   ") && archive.rename(copyID, to: "  My GTA  "))
        precondition(archive.profiles.last!.name == "My GTA")
        archive.delete(copyID)
        precondition(archive.profiles.count == starter.profiles.count && archive.selectedID == source.id)
        for profile in archive.profiles { archive.delete(profile.id) }
        precondition(archive.profiles.count == 1 && archive.selected.id == archive.profiles[0].id)
        archive.add(from: .gtaV)
        archive.add(from: .gtaV)
        precondition(archive.profiles.map(\.name).suffix(2) == ["GTA V", "GTA V 2"], "Names stay unique")
    }

    // MARK: Transmission buffering

    static func reportBuffering() {
        let pressed = GamepadReport(buttons: 1).data
        let released = GamepadReport.zero.data
        precondition(GamepadReport.releasesPress(from: pressed, to: released))
        precondition(GamepadReport.releasesPress(from: GamepadReport(hat: 2).data, to: released))
        precondition(!GamepadReport.releasesPress(from: pressed, to: GamepadReport(buttons: 1, leftX: 40).data))
        precondition(!GamepadReport.releasesPress(from: Data([1]), to: Data([0])), "Battery data never matches")

        let keep: (Data?, Data, Data) -> Bool = { GamepadReport.mustDeliver($1, before: $2, after: $0) }

        // A tap that happens entirely while backpressured still reaches the host as press then release.
        var buffer = GamepadReportBuffer<Int, Data>()
        buffer.enqueue(pressed, for: 1, preserving: keep)
        buffer.enqueue(released, for: 1, preserving: keep)
        precondition(buffer.popFirst()?.1 == pressed && buffer.popFirst()?.1 == released && buffer.popFirst() == nil)

        // Continuous axis changes keep only the newest state.
        buffer.enqueue(GamepadReport(leftX: 10).data, for: 1, preserving: keep)
        buffer.enqueue(GamepadReport(leftX: 20).data, for: 1, preserving: keep)
        precondition(buffer.popFirst()?.1 == GamepadReport(leftX: 20).data && buffer.popFirst() == nil)

        // Rapid taps are bounded and always end at the newest state.
        for index in 0..<20 {
            buffer.enqueue(index.isMultiple(of: 2) ? pressed : released, for: 1, preserving: keep)
        }
        var drained: [Data] = []
        while let (_, value) = buffer.popFirst() { drained.append(value) }
        precondition(drained == [pressed, released, pressed, released], "Bounded, ordered edges: \(drained.count)")

        // A release between two presses of the same button is kept.
        precondition(GamepadReport.mustDeliver(released, before: pressed, after: pressed))
        precondition(!GamepadReport.mustDeliver(pressed, before: pressed, after: released))

        // A quick steering flick that happens entirely while backpressured still reaches its peak:
        // the host gets full right, then center (previously only center arrived).
        let center = GamepadReport.zero.data
        let fullRight = GamepadReport(leftX: 127).data
        let fullLeft = GamepadReport(leftX: -127).data
        buffer.markDelivered(center, for: 1)
        buffer.enqueue(GamepadReport(leftX: 60).data, for: 1, preserving: keep)
        buffer.enqueue(fullRight, for: 1, preserving: keep)
        buffer.enqueue(GamepadReport(leftX: 30).data, for: 1, preserving: keep)
        buffer.enqueue(center, for: 1, preserving: keep)
        drained = []
        while let (_, value) = buffer.popFirst() { drained.append(value) }
        precondition(drained == [fullRight, center], "Flick peak kept, approach coalesced: \(drained.count)")

        // Right-to-left swerve keeps both extremes.
        buffer.markDelivered(center, for: 1)
        for value in [fullRight, fullLeft, center] { buffer.enqueue(value, for: 1, preserving: keep) }
        drained = []
        while let (_, value) = buffer.popFirst() { drained.append(value) }
        precondition(drained == [fullRight, fullLeft, center], "Both swerve extremes kept")

        // Peaks on triggers and the other axes count too; small jitter does not.
        precondition(GamepadReport.mustDeliver(GamepadReport(rightTrigger: 255).data, before: center, after: center))
        precondition(GamepadReport.mustDeliver(GamepadReport(rightY: -90).data, before: center, after: center))
        precondition(!GamepadReport.mustDeliver(GamepadReport(leftX: 2).data, before: center, after: center))
        precondition(!GamepadReport.mustDeliver(fullRight, before: center, after: nil), "No reference, no peak")
        buffer.enqueue(GamepadReport(leftX: 2).data, for: 1, preserving: keep)
        buffer.enqueue(center, for: 1, preserving: keep)
        precondition(buffer.popFirst()?.1 == center && buffer.popFirst() == nil, "Jitter coalesces")

        // Clearing a key forgets its delivered reference.
        buffer.markDelivered(center, for: 1)
        buffer.removeValue(for: 1)
        buffer.enqueue(fullRight, for: 1, preserving: keep)
        buffer.enqueue(center, for: 1, preserving: keep)
        precondition(buffer.popFirst()?.1 == center && buffer.popFirst() == nil)

        // Peeking does not remove; a key with more states waits behind other keys.
        buffer.enqueue(pressed, for: 1, preserving: keep)
        buffer.enqueue(Data([7]), for: 2)
        buffer.enqueue(released, for: 1, preserving: keep)
        precondition(buffer.first?.0 == 1 && buffer.first?.1 == pressed && buffer.contains(1))
        buffer.removeFirst()
        precondition(buffer.first?.0 == 2)
        buffer.removeFirst()
        precondition(buffer.first?.1 == released)
        buffer.removeValue(for: 1)
        precondition(buffer.first == nil && !buffer.contains(1))
    }
}
