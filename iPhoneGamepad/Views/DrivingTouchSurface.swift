import SwiftUI
import UIKit

struct DrivingTouchSurface: UIViewRepresentable {
    var resetToken: Int
    /// False while settings, editing, or the connection sheet cover gameplay, or the app is inactive.
    var isActive: Bool
    var haptics: Bool
    var profile: DrivingProfile
    var monitor: DrivingMonitorModel? = nil
    var editTool: GamepadEditTool? = nil
    var selectedTarget: DrivingTarget? = nil
    var onEdit: (DrivingLayoutConfiguration, DrivingTarget) -> Void = { _, _ in }
    var onReport: (GamepadReport) -> Void

    func makeUIView(context: Context) -> DrivingTouchSurfaceView {
        let view = DrivingTouchSurfaceView()
        view.onReport = onReport
        return view
    }

    func updateUIView(_ view: DrivingTouchSurfaceView, context: Context) {
        view.onReport = onReport
        view.onEdit = onEdit
        view.haptics = haptics
        view.monitor = monitor
        view.editTool = editTool
        if let selectedTarget { view.selectedTarget = selectedTarget }
        if view.profile != profile { view.apply(profile) }
        if view.resetToken != resetToken {
            view.resetToken = resetToken
            view.releaseAll(emit: false)
        }
        view.isActive = isActive
    }

    static func dismantleUIView(_ view: DrivingTouchSurfaceView, coordinator: ()) { view.shutDown() }
}

/// UIKit adapter: maps UITouch identity to stable finger IDs, runs motion sampling and timing,
/// and draws the cockpit. Ownership and analog logic live in `DrivingCockpitState`.
final class DrivingTouchSurfaceView: UIView {
    var onReport: (GamepadReport) -> Void = { _ in }
    var onEdit: (DrivingLayoutConfiguration, DrivingTarget) -> Void = { _, _ in }
    var haptics = true
    var resetToken = 0
    weak var monitor: DrivingMonitorModel?
    var isActive = false {
        didSet {
            guard oldValue != isActive else { return }
            if !isActive { releaseAll() }
            updateMotion()
        }
    }
    var editTool: GamepadEditTool? {
        didSet {
            guard oldValue != editTool else { return }
            editTouch = nil
            releaseAll(emit: false)
            updateMotion()
        }
    }
    var selectedTarget: DrivingTarget?
    private(set) var profile = DrivingTemplate.genericRacing.makeProfile()

    private var state = DrivingCockpitState()
    private let motion = MotionSteeringSource()
    private var fingers: [ObjectIdentifier: Int] = [:]
    private var nextID = 0
    private var lastSize = CGSize.zero
    private var displayLink: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private var monitorScheduled = false
    private let feedback = UIImpactFeedbackGenerator(style: .light)

    private var editTouch: ObjectIdentifier?
    private var editOrigin = CGPoint.zero
    private var editFrame = CGRect.zero
    private var editScale: CGFloat = 1

    private let panel = UIColor(red: 0.115, green: 0.125, blue: 0.145, alpha: 1)
    private let rim = UIColor(red: 0.20, green: 0.215, blue: 0.24, alpha: 1)
    private let throttleColor = UIColor(red: 0.49, green: 0.85, blue: 0.72, alpha: 1)
    private let brakeColor = UIColor(red: 0.98, green: 0.46, blue: 0.44, alpha: 1)
    private let latchColor = UIColor(red: 0.98, green: 0.78, blue: 0.40, alpha: 1)
    private let label = UIColor.white.withAlphaComponent(0.85)
    private let secondary = UIColor.white.withAlphaComponent(0.45)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isOpaque = true
        accessibilityIdentifier = "cockpit.surface"
        backgroundColor = UIColor(red: 0.07, green: 0.075, blue: 0.085, alpha: 1)
        motion.onUpdate = { [weak self] value in self?.motionChanged(value) }
        motion.orientationProvider = { [weak self] in self?.interfaceOrientation }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private var interfaceOrientation: MotionOrientation? {
        switch window?.windowScene?.interfaceOrientation {
        case .landscapeLeft?: .landscapeLeft
        case .landscapeRight?: .landscapeRight
        default: nil
        }
    }

    private var isEditing: Bool { editTool != nil }

    // MARK: Lifecycle

    override func layoutSubviews() {
        super.layoutSubviews()
        let safeBounds = bounds.inset(by: safeAreaInsets).insetBy(dx: 12, dy: 10)
        if bounds.size != lastSize || state.layout.bounds != safeBounds {
            lastSize = bounds.size
            releaseAll()
            state.setBounds(safeBounds)
            rebuildAccessibility()
        }
        setNeedsDisplay()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            stopTicking()
            motion.stop()
        } else {
            updateMotion()
        }
    }

    /// Profile, steering source, or layout changed: start from neutral.
    func apply(_ newProfile: DrivingProfile) {
        releaseAll()
        profile = newProfile
        state.apply(newProfile)
        motion.tuning = newProfile.motion
        rebuildAccessibility()
        updateMotion()
        setNeedsDisplay()
    }

    func releaseAll(emit: Bool = true) {
        fingers.removeAll()
        state.reset()
        if motion.isRunning { motion.interrupt() }
        stopTicking()
        if emit { onReport(.zero) }
        updateAccessibilityValues()
        scheduleMonitorUpdate()
        setNeedsDisplay()
    }

    func shutDown() {
        motion.stop()
        releaseAll()
    }

    private func updateMotion() {
        let wanted = isActive && !isEditing && window != nil && profile.steeringSource == .motion
        if wanted {
            motion.tuning = profile.motion
            motion.start()
        } else {
            motion.stop()
        }
        setNeedsDisplay()
    }

    private func motionChanged(_ value: Double) {
        guard !isEditing else { return }
        if value != state.motionSteering {
            state.setMotionSteering(value)
            publish()
        } else {
            setNeedsDisplay()
        }
    }

    // MARK: Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if isEditing {
            beginEdit(touches)
            return
        }
        let now = CACurrentMediaTime()
        var began = false
        for touch in touches {
            nextID += 1
            guard let target = state.begin(nextID, at: touch.location(in: self), time: now) else { continue }
            fingers[ObjectIdentifier(touch)] = nextID
            if target == .calibrate { motion.calibrate() }
            began = true
        }
        if began { playHaptic() }
        if state.needsTimeUpdates { startTicking() }
        publish()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if isEditing {
            moveEdit(touches)
            return
        }
        for touch in touches {
            guard let id = fingers[ObjectIdentifier(touch)] else { continue }
            state.move(id, to: touch.location(in: self))
        }
        publish()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { end(touches, cancelled: false) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { end(touches, cancelled: true) }

    private func end(_ touches: Set<UITouch>, cancelled: Bool) {
        if isEditing {
            if touches.contains(where: { ObjectIdentifier($0) == editTouch }) { editTouch = nil }
            return
        }
        for touch in touches {
            guard let id = fingers.removeValue(forKey: ObjectIdentifier(touch)) else { continue }
            state.end(id, cancelled: cancelled)
        }
        if state.needsTimeUpdates { startTicking() }
        publish()
    }

    private func publish() {
        guard !isEditing else { return }
        onReport(state.report)
        updateAccessibilityValues()
        scheduleMonitorUpdate()
        setNeedsDisplay()
    }

    private func playHaptic() {
        guard haptics, profile.hapticsEnabled, profile.hapticIntensity > 0 else { return }
        feedback.impactOccurred(intensity: CGFloat(profile.hapticIntensity))
    }

    // MARK: Timing (wheel return and tap pulses)

    private func startTicking() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        displayLink = link
        lastTick = 0
    }

    private func stopTicking() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        // Bound a single step so a stalled frame cannot jump the wheel.
        let elapsed = lastTick == 0 ? link.duration : min(0.05, now - lastTick)
        lastTick = now
        let needsMore = state.advance(to: now, elapsed: elapsed)
        publish()
        if !needsMore { stopTicking() }
    }

    // MARK: Monitor

    private func scheduleMonitorUpdate() {
        guard monitor != nil, !monitorScheduled else { return }
        monitorScheduled = true
        // At most ten updates per second, always ending with the latest state.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self else { return }
            self.monitorScheduled = false
            self.monitor?.snapshot = DrivingMonitorSnapshot(
                steering: self.state.steeringOutput, accelerator: self.state.acceleratorValue,
                brake: self.state.brakeValue,
                outputs: ControllerOutput.allCases.filter { self.state.activeOutputs.contains($0) }.map(\.shortLabel),
                motion: self.profile.steeringSource == .motion ? self.motionStatusText.title : nil)
        }
    }

    // MARK: Layout editing

    private func beginEdit(_ touches: Set<UITouch>) {
        guard editTouch == nil, let touch = touches.first else { return }
        let point = touch.location(in: self)
        var hit = state.layout.target(at: point)
        if let selectedTarget, state.layout.contains(selectedTarget, point, slop: 0) { hit = selectedTarget }
        guard let target = hit, let frame = state.layout.frames[target] else { return }
        selectedTarget = target
        editTouch = ObjectIdentifier(touch)
        editOrigin = point
        editFrame = frame
        editScale = profile.layout.placements[target.key]?.scale ?? 1
        onEdit(profile.layout, target)
        setNeedsDisplay()
    }

    private func moveEdit(_ touches: Set<UITouch>) {
        guard let editTool, let target = selectedTarget,
            let touch = touches.first(where: { ObjectIdentifier($0) == editTouch })
        else { return }
        let point = touch.location(in: self)
        var center = CGPoint(x: editFrame.midX, y: editFrame.midY)
        var scale = editScale
        switch editTool {
        case .move:
            center.x += point.x - editOrigin.x
            center.y += point.y - editOrigin.y
        case .resize:
            let delta = (point.x - editOrigin.x) - (point.y - editOrigin.y)
            scale = min(DrivingLayout.scaleRange.upperBound, max(DrivingLayout.scaleRange.lowerBound, editScale * (1 + delta / 150)))
        }
        let bounds = state.layout.bounds
        var configuration = profile.layout
        configuration.place(target, center: center, scale: scale, in: bounds)
        // Persist the resolved center rather than a position beyond the edge.
        if let frame = DrivingLayout(bounds: bounds, profile: profile, configuration: configuration).frames[target] {
            configuration.place(target, center: CGPoint(x: frame.midX, y: frame.midY), scale: scale, in: bounds)
        }
        profile.layout = configuration
        state.setLayoutConfiguration(configuration)
        onEdit(configuration, target)
        rebuildAccessibility()
        setNeedsDisplay()
    }

    // MARK: Drawing

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        backgroundColor?.setFill()
        context.fill(bounds)
        let layout = state.layout
        let overlaps = isEditing ? layout.overlappingTargets : []
        for target in layout.targets {
            guard let frame = layout.frames[target] else { continue }
            switch target {
            case .wheel: drawWheel(in: frame, context: context)
            case .steeringStick:
                drawStick(
                    in: frame, vector: CGPoint(x: state.stickSteering, y: 0), title: "STEER",
                    active: state.isTouched(target))
            case .lookStick: drawStick(in: frame, vector: state.look, title: "LOOK", active: state.isTouched(target))
            case .brake:
                drawPedal("BRAKE", value: state.brakeValue, active: state.isTouched(target), color: brakeColor, in: frame)
            case .accelerator:
                drawPedal(
                    "THROTTLE", value: state.acceleratorValue, active: state.isTouched(target), color: throttleColor,
                    in: frame)
            case .calibrate: drawCalibrate(in: frame)
            case .action(let id): if let slot = state.slot(id) { drawAction(slot, in: frame) }
            }
            if isEditing {
                let outline = UIBezierPath(
                    roundedRect: frame.insetBy(dx: -3, dy: -3), cornerRadius: target.isRound ? frame.width / 2 : 14)
                if overlaps.contains(target) {
                    latchColor.setStroke()
                } else if target == selectedTarget {
                    throttleColor.setStroke()
                } else {
                    UIColor.white.withAlphaComponent(0.25).setStroke()
                }
                outline.lineWidth = target == selectedTarget || overlaps.contains(target) ? 3 : 1
                outline.stroke()
            }
        }
        if isEditing, !overlaps.isEmpty {
            let area = DrivingLayout.contentArea(layout.bounds)
            drawText(
                "Orange controls overlap and can't be used independently.",
                centeredAt: CGPoint(x: area.midX, y: area.maxY - 8),
                font: .systemFont(ofSize: 12, weight: .semibold), color: latchColor, maxWidth: area.width)
        }
    }

    private func drawWheel(in frame: CGRect, context: CGContext) {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let radius = frame.width / 2
        let thickness = max(14, radius * 0.17)
        let active = state.isTouched(.wheel)

        UIColor.white.withAlphaComponent(0.02).setFill()
        UIBezierPath(ovalIn: frame.insetBy(dx: -10, dy: -10)).fill()

        context.saveGState()
        context.translateBy(x: center.x, y: center.y)
        context.rotate(by: CGFloat(state.wheel.angle * .pi / 180))
        let ring = UIBezierPath(
            arcCenter: .zero, radius: radius - thickness / 2, startAngle: 0, endAngle: .pi * 2, clockwise: true)
        ring.lineWidth = thickness
        rim.setStroke()
        ring.stroke()
        let edge = UIBezierPath(arcCenter: .zero, radius: radius, startAngle: 0, endAngle: .pi * 2, clockwise: true)
        edge.lineWidth = 1.5
        (active ? throttleColor.withAlphaComponent(0.7) : UIColor.white.withAlphaComponent(0.12)).setStroke()
        edge.stroke()
        let hubRadius = radius * 0.24
        for spokeAngle in [CGFloat.pi, 0, CGFloat.pi / 2] {
            let spoke = UIBezierPath()
            spoke.move(to: CGPoint(x: cos(spokeAngle) * hubRadius, y: sin(spokeAngle) * hubRadius))
            spoke.addLine(
                to: CGPoint(x: cos(spokeAngle) * (radius - thickness), y: sin(spokeAngle) * (radius - thickness)))
            spoke.lineWidth = max(8, radius * 0.07)
            spoke.lineCapStyle = .round
            rim.setStroke()
            spoke.stroke()
        }
        // Top-center marker shows rotation, including past a full turn.
        let marker = CGRect(x: -thickness * 0.35, y: -radius + 2, width: thickness * 0.7, height: thickness - 4)
        throttleColor.withAlphaComponent(active ? 1 : 0.75).setFill()
        UIBezierPath(roundedRect: marker, cornerRadius: 3).fill()
        context.restoreGState()

        let hub = CGRect(x: center.x - hubRadius, y: center.y - hubRadius, width: hubRadius * 2, height: hubRadius * 2)
        panel.setFill()
        UIBezierPath(ovalIn: hub).fill()
        UIColor.white.withAlphaComponent(0.10).setStroke()
        UIBezierPath(ovalIn: hub).stroke()
        drawText(
            steeringText, centeredAt: CGPoint(x: center.x, y: center.y - 6),
            font: .monospacedDigitSystemFont(ofSize: 17, weight: .semibold), color: label)
        drawText(
            "STEER", centeredAt: CGPoint(x: center.x, y: center.y + 13),
            font: .systemFont(ofSize: 9, weight: .semibold), color: secondary)
    }

    private var steeringText: String {
        let percent = Int((state.steeringOutput * 100).rounded())
        return percent == 0 ? "0%" : "\(percent < 0 ? "L" : "R") \(abs(percent))%"
    }

    private func drawStick(in frame: CGRect, vector: CGPoint, title: String, active: Bool) {
        let well = UIBezierPath(ovalIn: frame)
        panel.setFill()
        well.fill()
        (active ? throttleColor.withAlphaComponent(0.65) : UIColor.white.withAlphaComponent(0.14)).setStroke()
        well.lineWidth = 1.5
        well.stroke()
        let travel = frame.width * 0.28
        let knobSize = frame.width * 0.42
        let knob = CGRect(
            x: frame.midX + vector.x * travel - knobSize / 2, y: frame.midY + vector.y * travel - knobSize / 2,
            width: knobSize, height: knobSize)
        rim.setFill()
        UIBezierPath(ovalIn: knob).fill()
        drawText(
            title, centeredAt: CGPoint(x: knob.midX, y: knob.midY), font: .systemFont(ofSize: 10, weight: .bold),
            color: secondary)
    }

    private func drawPedal(_ title: String, value: Double, active: Bool, color: UIColor, in frame: CGRect) {
        let shape = UIBezierPath(roundedRect: frame, cornerRadius: 18)
        panel.setFill()
        shape.fill()
        if value > 0, let context = UIGraphicsGetCurrentContext() {
            context.saveGState()
            shape.addClip()
            let height = frame.height * CGFloat(value)
            color.withAlphaComponent(0.28).setFill()
            UIRectFill(CGRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height))
            context.restoreGState()
        }
        UIColor.white.withAlphaComponent(0.05).setFill()
        var y = frame.minY + 44
        while y < frame.maxY - 40 {
            UIRectFill(CGRect(x: frame.minX + 16, y: y, width: frame.width - 32, height: 2))
            y += 14
        }
        shape.lineWidth = active ? 2 : 1
        (active ? color : UIColor.white.withAlphaComponent(0.12)).setStroke()
        shape.stroke()
        drawText(
            title, centeredAt: CGPoint(x: frame.midX, y: frame.minY + 22),
            font: .systemFont(ofSize: 11, weight: .bold), color: active ? color : label, maxWidth: frame.width - 8)
        drawText(
            "\(Int((value * 100).rounded()))%", centeredAt: CGPoint(x: frame.midX, y: frame.maxY - 22),
            font: .monospacedDigitSystemFont(ofSize: 15, weight: .semibold), color: label)
    }

    private var motionStatusText: (title: String, detail: String, prominent: Bool) {
        guard motion.isRunning || motion.status == .unavailable else {
            return ("MOTION PAUSED", "Resumes when gameplay is active", false)
        }
        switch motion.status {
        case .needsCalibration: return ("SET CENTER", "Hold comfortably, then tap here", true)
        case .rearming: return ("STEERING PAUSED", "Return the phone to center", true)
        case .active: return ("CENTER", "Steering \(steeringText) · tap to recenter", false)
        case .unreliable: return ("HOLD MORE UPRIGHT", "Phone is too flat to steer", true)
        case .unavailable: return ("NO MOTION SENSOR", "Choose wheel or stick in settings", true)
        }
    }

    private func drawCalibrate(in frame: CGRect) {
        let status = motionStatusText
        let touched = state.isTouched(.calibrate)
        let shape = UIBezierPath(roundedRect: frame, cornerRadius: 14)
        (touched ? UIColor.white.withAlphaComponent(0.16) : panel).setFill()
        shape.fill()
        shape.lineWidth = status.prominent ? 2 : 1
        (status.prominent ? latchColor : UIColor.white.withAlphaComponent(0.12)).setStroke()
        shape.stroke()
        drawText(
            status.title, centeredAt: CGPoint(x: frame.midX, y: frame.midY - 9),
            font: .systemFont(ofSize: 12, weight: .bold), color: status.prominent ? latchColor : label,
            maxWidth: frame.width - 12)
        drawText(
            status.detail, centeredAt: CGPoint(x: frame.midX, y: frame.midY + 8),
            font: .systemFont(ofSize: 10, weight: .medium), color: secondary, maxWidth: frame.width - 12)
        // Local steering output bar (not vehicle telemetry).
        let barWidth = frame.width - 32
        let bar = CGRect(x: frame.midX - barWidth / 2, y: frame.maxY - 6, width: barWidth, height: 2)
        UIColor.white.withAlphaComponent(0.08).setFill()
        UIRectFill(bar)
        let value = CGFloat(state.steeringOutput)
        if value != 0 {
            let width = abs(value) * barWidth / 2
            throttleColor.setFill()
            UIRectFill(CGRect(x: value > 0 ? bar.midX : bar.midX - width, y: bar.minY, width: width, height: 2))
        }
    }

    private func drawAction(_ slot: DrivingActionSlot, in frame: CGRect) {
        let engaged = state.actions.isEngaged(slot.id)
        let touched = state.actions.isTouched(slot.id)
        let latched = state.actions.isLatched(slot.id)
        let unbound = slot.output == .unbound
        let tint = latched ? latchColor : throttleColor
        let shape = UIBezierPath(roundedRect: frame, cornerRadius: 12)
        (engaged || touched ? tint.withAlphaComponent(0.22) : panel).setFill()
        shape.fill()
        shape.lineWidth = engaged ? 2 : 1
        (engaged ? tint : UIColor.white.withAlphaComponent(unbound ? 0.06 : 0.14)).setStroke()
        shape.stroke()
        drawText(
            slot.buttonText, centeredAt: CGPoint(x: frame.midX, y: frame.midY - 6),
            font: .systemFont(ofSize: 11, weight: .bold), color: unbound ? secondary : label,
            maxWidth: frame.width - 8)
        let detail = latched ? "LATCHED · \(slot.output.shortLabel)" : slot.output.shortLabel
        drawText(
            detail, centeredAt: CGPoint(x: frame.midX, y: frame.midY + 10),
            font: .systemFont(ofSize: 9, weight: .semibold), color: latched ? latchColor : secondary,
            maxWidth: frame.width - 8)
    }

    /// Shrinks text to fit `maxWidth` rather than letting it spill out of its control.
    private func drawText(
        _ text: String, centeredAt point: CGPoint, font: UIFont, color: UIColor, maxWidth: CGFloat = .greatestFiniteMagnitude
    ) {
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        var size = (text as NSString).size(withAttributes: attributes)
        if size.width > maxWidth, size.width > 0 {
            let scaled = font.withSize(max(7, font.pointSize * maxWidth / size.width))
            attributes[.font] = scaled
            size = (text as NSString).size(withAttributes: attributes)
        }
        (text as NSString).draw(
            at: CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2), withAttributes: attributes)
    }

    // MARK: Accessibility

    private func rebuildAccessibility() {
        accessibilityElements = state.layout.targets.compactMap { target -> UIAccessibilityElement? in
            guard let frame = state.layout.frames[target] else { return nil }
            let element = DrivingAccessibilityElement(accessibilityContainer: self)
            element.target = target
            element.accessibilityLabel = spokenLabel(for: target)
            element.accessibilityFrameInContainerSpace = frame
            switch target {
            case .action, .calibrate:
                element.accessibilityTraits = .button
                element.activate = { [weak self] in self?.accessibilityPress(target) }
            default:
                element.accessibilityTraits = .staticText
            }
            return element
        }
        updateAccessibilityValues()
    }

    private func spokenLabel(for target: DrivingTarget) -> String {
        switch target {
        case .wheel: "Steering wheel"
        case .steeringStick: "Steering stick"
        case .lookStick: "Camera look stick"
        case .brake: "Brake pedal"
        case .accelerator: "Accelerator pedal"
        case .calibrate: "Set motion steering center"
        case .action(let id): state.slot(id).map { "\($0.title), \($0.output.label)" } ?? "Action"
        }
    }

    private func updateAccessibilityValues() {
        for case let element as DrivingAccessibilityElement in accessibilityElements ?? [] {
            switch element.target {
            case .wheel?, .steeringStick?: element.accessibilityValue = "\(Int((state.steeringOutput * 100).rounded())) percent"
            case .brake?: element.accessibilityValue = "\(Int((state.brakeValue * 100).rounded())) percent"
            case .accelerator?: element.accessibilityValue = "\(Int((state.acceleratorValue * 100).rounded())) percent"
            case .calibrate?: element.accessibilityValue = motionStatusText.title.capitalized
            case .action(let id)?:
                element.accessibilityValue = state.actions.isLatched(id) ? "Latched" : nil
            default: break
            }
        }
    }

    private func accessibilityPress(_ target: DrivingTarget) {
        guard !isEditing, let frame = state.layout.frames[target] else { return }
        nextID += 1
        let id = nextID
        let point = CGPoint(x: frame.midX, y: frame.midY)
        guard state.begin(id, at: point, time: CACurrentMediaTime()) == target else {
            state.end(id, cancelled: true)
            return
        }
        if target == .calibrate { motion.calibrate() }
        if state.needsTimeUpdates { startTicking() }
        publish()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self else { return }
            self.state.end(id, cancelled: false)
            if self.state.needsTimeUpdates { self.startTicking() }
            self.publish()
        }
    }
}

private final class DrivingAccessibilityElement: UIAccessibilityElement {
    var target: DrivingTarget?
    var activate: (() -> Void)?
    override func accessibilityActivate() -> Bool {
        guard let activate else { return false }
        activate()
        return true
    }
}
