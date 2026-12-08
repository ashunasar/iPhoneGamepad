import CoreGraphics
import Foundation

enum DrivingTarget: Hashable, Sendable {
    case wheel, steeringStick, lookStick, brake, accelerator, calibrate
    case action(UUID)

    /// Stable persistence key for custom placements.
    var key: String {
        switch self {
        case .wheel: "wheel"
        case .steeringStick: "steeringStick"
        case .lookStick: "lookStick"
        case .brake: "brake"
        case .accelerator: "accelerator"
        case .calibrate: "calibrate"
        case .action(let id): "action.\(id.uuidString)"
        }
    }

    /// Analog controls accept exactly one owning finger.
    var isAnalog: Bool {
        switch self {
        case .wheel, .steeringStick, .lookStick, .brake, .accelerator: true
        case .calibrate, .action: false
        }
    }

    var isRound: Bool {
        switch self {
        case .wheel, .steeringStick, .lookStick: true
        default: false
        }
    }
}

/// Default cockpit arrangements, computed inside the safe area with the toolbar band kept clear.
///
/// - Wheel or stick steering (phone on a stand or table): steering control, a column of action
///   buttons, then brake and accelerator side by side at the edge. Driving with the wheel and both
///   pedals uses three fingers.
/// - Motion steering (handheld): brake under one thumb and accelerator under the other at the two
///   edges, with recenter, actions, and the optional look stick between them.
///
/// Left-handed mirrors the arrangement. Custom placements then override individual controls.
struct DrivingLayout: Equatable, Sendable {
    static let toolbarBand: CGFloat = 48
    static let minimumTarget: CGFloat = 44
    static let scaleRange: ClosedRange<CGFloat> = 0.6...2

    let bounds: CGRect
    /// Drawing order (back to front).
    let targets: [DrivingTarget]
    private(set) var frames: [DrivingTarget: CGRect] = [:]

    init(
        bounds: CGRect, source: SteeringSource, actions: [UUID], lookStick: Bool,
        configuration: DrivingLayoutConfiguration = .init()
    ) {
        self.bounds = bounds
        var targets: [DrivingTarget]
        switch source {
        case .wheel: targets = [.wheel]
        case .stick: targets = [.steeringStick]
        case .motion: targets = [.calibrate]
        }
        targets += [.brake, .accelerator]
        if lookStick { targets.append(.lookStick) }
        targets += actions.map { DrivingTarget.action($0) }
        self.targets = targets
        guard bounds.width > Self.minimumTarget * 3, bounds.height > Self.toolbarBand + Self.minimumTarget else {
            return
        }
        var defaults =
            source == .motion
            ? Self.handheldFrames(bounds: bounds, actions: actions, lookStick: lookStick)
            : Self.stationaryFrames(bounds: bounds, source: source, actions: actions, lookStick: lookStick)
        if configuration.leftHanded {
            defaults = defaults.mapValues { Self.mirror($0, in: bounds) }
        }
        for target in targets {
            guard let original = defaults[target] else { continue }
            frames[target] = Self.resolve(
                original, placement: configuration.placements[target.key], round: target.isRound, in: bounds)
        }
    }

    init(bounds: CGRect, profile: DrivingProfile, configuration: DrivingLayoutConfiguration? = nil) {
        self.init(
            bounds: bounds, source: profile.steeringSource, actions: profile.actions.map(\.id),
            lookStick: profile.lookStick, configuration: configuration ?? profile.layout)
    }

    static func contentArea(_ bounds: CGRect) -> CGRect {
        CGRect(
            x: bounds.minX, y: bounds.minY + toolbarBand, width: bounds.width,
            height: max(0, bounds.height - toolbarBand))
    }

    func center(of target: DrivingTarget) -> CGPoint {
        guard let frame = frames[target] else { return .zero }
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    func radius(of target: DrivingTarget) -> CGFloat { (frames[target]?.width ?? 0) / 2 }

    func contains(_ target: DrivingTarget, _ point: CGPoint, slop: CGFloat = 6) -> Bool {
        guard let frame = frames[target] else { return false }
        if target.isRound {
            return hypot(point.x - frame.midX, point.y - frame.midY) <= frame.width / 2 + slop
        }
        return frame.insetBy(dx: -slop, dy: -slop).contains(point)
    }

    /// Where controls overlap, the smaller one wins so a button never hides under a pedal or wheel.
    func target(at point: CGPoint) -> DrivingTarget? {
        let ordered = targets.filter { frames[$0] != nil }.sorted { area(of: $0) < area(of: $1) }
        return ordered.first { contains($0, point) }
    }

    /// Controls whose shapes intersect. Overlaps make simultaneous use unreliable.
    var overlappingTargets: Set<DrivingTarget> {
        var result = Set<DrivingTarget>()
        let present = targets.filter { frames[$0] != nil }
        for (index, first) in present.enumerated() {
            for second in present[(index + 1)...] where Self.overlap(first, frames[first]!, second, frames[second]!) {
                result.insert(first)
                result.insert(second)
            }
        }
        return result
    }

    private func area(of target: DrivingTarget) -> CGFloat {
        guard let frame = frames[target] else { return .infinity }
        return frame.width * frame.height
    }

    // MARK: Defaults

    private static func stationaryFrames(
        bounds: CGRect, source: SteeringSource, actions: [UUID], lookStick: Bool
    ) -> [DrivingTarget: CGRect] {
        let area = contentArea(bounds)
        let gap: CGFloat = 12
        var frames: [DrivingTarget: CGRect] = [:]
        let pedalWidth = min(124, max(84, area.width * 0.13))
        let pedalHeight = min(270, max(150, area.height * 0.86))
        let accelerator = CGRect(
            x: area.maxX - pedalWidth, y: area.maxY - pedalHeight, width: pedalWidth, height: pedalHeight)
        let brake = accelerator.offsetBy(dx: -(pedalWidth + gap), dy: 0)
        frames[.accelerator] = accelerator
        frames[.brake] = brake

        let lookDiameter: CGFloat = lookStick ? 128 : 0
        let actionHeight = area.height - (lookStick ? lookDiameter + gap : 0)
        let maximumRows = max(1, Int((actionHeight + 8) / (minimumTarget + 8)))
        let columns =
            actions.isEmpty ? 0 : min(4, max(2, Int((Double(actions.count) / Double(maximumRows)).rounded(.up))))
        let gridWidth = columns > 0 ? CGFloat(columns) * 64 + CGFloat(columns - 1) * 8 : 0
        let columnWidth = max(lookDiameter, gridWidth)
        let columnMinX = brake.minX - gap - columnWidth
        if columns > 0 {
            let rect = CGRect(x: columnMinX, y: area.minY, width: columnWidth, height: actionHeight)
            let cells = grid(actions.count, columns: columns, in: rect, maximumCell: CGSize(width: 64, height: 56))
            for (id, cell) in zip(actions, cells) { frames[.action(id)] = cell }
        }
        if lookStick {
            frames[.lookStick] = CGRect(
                x: columnMinX + (columnWidth - lookDiameter) / 2, y: area.maxY - lookDiameter, width: lookDiameter,
                height: lookDiameter)
        }

        let steeringMaxX = (columnWidth > 0 ? columnMinX : brake.minX) - gap
        let region = CGRect(x: area.minX, y: area.minY, width: max(0, steeringMaxX - area.minX), height: area.height)
        switch source {
        case .wheel:
            let diameter = max(minimumTarget, min(region.width, region.height))
            frames[.wheel] = CGRect(
                x: region.midX - diameter / 2, y: region.midY - diameter / 2, width: diameter, height: diameter)
        case .stick:
            let diameter = max(minimumTarget, min(170, region.width, region.height))
            let centerY = min(region.maxY - diameter / 2, region.minY + region.height * 0.6)
            frames[.steeringStick] = CGRect(
                x: region.midX - diameter / 2, y: centerY - diameter / 2, width: diameter, height: diameter)
        case .motion:
            break
        }
        return frames
    }

    private static func handheldFrames(bounds: CGRect, actions: [UUID], lookStick: Bool) -> [DrivingTarget: CGRect] {
        let area = contentArea(bounds)
        let gap: CGFloat = 12
        var frames: [DrivingTarget: CGRect] = [:]
        let pedalWidth = min(150, max(96, area.width * 0.17))
        let pedalHeight = min(290, max(150, area.height * 0.9))
        let brake = CGRect(x: area.minX, y: area.maxY - pedalHeight, width: pedalWidth, height: pedalHeight)
        let accelerator = CGRect(
            x: area.maxX - pedalWidth, y: area.maxY - pedalHeight, width: pedalWidth, height: pedalHeight)
        frames[.brake] = brake
        frames[.accelerator] = accelerator

        let middle = CGRect(
            x: brake.maxX + gap, y: area.minY, width: max(minimumTarget, accelerator.minX - gap - brake.maxX - gap),
            height: area.height)
        let calibrateWidth = min(220, middle.width)
        let calibrate = CGRect(x: middle.midX - calibrateWidth / 2, y: middle.minY, width: calibrateWidth, height: 52)
        frames[.calibrate] = calibrate

        let lookDiameter = lookStick ? min(130, middle.height * 0.4) : 0
        if lookStick {
            frames[.lookStick] = CGRect(
                x: middle.midX - lookDiameter / 2, y: middle.maxY - lookDiameter, width: lookDiameter,
                height: lookDiameter)
        }
        let actionTop = calibrate.maxY + gap
        let actionHeight = middle.maxY - actionTop - (lookStick ? lookDiameter + gap : 0)
        if !actions.isEmpty, actionHeight > 0 {
            let maximumRows = max(1, Int((actionHeight + 8) / (minimumTarget + 8)))
            let needed = Int((Double(actions.count) / Double(maximumRows)).rounded(.up))
            let columns = min(6, max(needed, min(actions.count, 4)))
            let rect = CGRect(x: middle.minX, y: actionTop, width: middle.width, height: actionHeight)
            let cells = grid(actions.count, columns: columns, in: rect, maximumCell: CGSize(width: 96, height: 56))
            for (id, cell) in zip(actions, cells) { frames[.action(id)] = cell }
        }
        return frames
    }

    static func grid(_ count: Int, columns: Int, in rect: CGRect, maximumCell: CGSize) -> [CGRect] {
        guard count > 0, columns > 0 else { return [] }
        let spacing: CGFloat = 8
        let rows = (count + columns - 1) / columns
        let width = max(
            minimumTarget, min(maximumCell.width, (rect.width - spacing * CGFloat(columns - 1)) / CGFloat(columns)))
        let height = max(
            minimumTarget, min(maximumCell.height, (rect.height - spacing * CGFloat(rows - 1)) / CGFloat(rows)))
        let totalHeight = height * CGFloat(rows) + spacing * CGFloat(rows - 1)
        let originY = rect.minY + max(0, (rect.height - totalHeight) / 2)
        return (0..<count).map { index in
            let row = index / columns
            let column = index % columns
            let itemsInRow = min(columns, count - row * columns)
            let rowWidth = width * CGFloat(itemsInRow) + spacing * CGFloat(itemsInRow - 1)
            let originX = rect.minX + (rect.width - rowWidth) / 2
            return CGRect(
                x: originX + CGFloat(column) * (width + spacing), y: originY + CGFloat(row) * (height + spacing),
                width: width, height: height)
        }
    }

    private static func mirror(_ frame: CGRect, in bounds: CGRect) -> CGRect {
        CGRect(x: bounds.minX + bounds.maxX - frame.maxX, y: frame.minY, width: frame.width, height: frame.height)
    }

    /// Applies a saved placement (normalized center, scale relative to the default size), then keeps the
    /// control fully inside the content area and at least the minimum touch size.
    private static func resolve(
        _ original: CGRect, placement: GamepadLayoutConfiguration.Placement?, round: Bool, in bounds: CGRect
    ) -> CGRect {
        let area = contentArea(bounds)
        guard let placement else { return clamp(original, in: area) }
        let scale =
            placement.scale.isFinite ? min(scaleRange.upperBound, max(scaleRange.lowerBound, placement.scale)) : 1
        var width = min(area.width, max(minimumTarget, original.width * scale))
        var height = min(area.height, max(minimumTarget, original.height * scale))
        if round {
            let diameter = min(width, height)
            width = diameter
            height = diameter
        }
        let x = placement.x.isFinite ? placement.x : 0.5
        let y = placement.y.isFinite ? placement.y : 0.5
        let center = CGPoint(x: bounds.minX + x * bounds.width, y: bounds.minY + y * bounds.height)
        return clamp(
            CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height), in: area)
    }

    private static func clamp(_ frame: CGRect, in area: CGRect) -> CGRect {
        let width = min(frame.width, area.width)
        let height = min(frame.height, area.height)
        return CGRect(
            x: min(area.maxX - width, max(area.minX, frame.minX)),
            y: min(area.maxY - height, max(area.minY, frame.minY)), width: width, height: height)
    }

    private static func overlap(_ a: DrivingTarget, _ aFrame: CGRect, _ b: DrivingTarget, _ bFrame: CGRect) -> Bool
    {
        switch (a.isRound, b.isRound) {
        case (true, true):
            return hypot(aFrame.midX - bFrame.midX, aFrame.midY - bFrame.midY) < (aFrame.width + bFrame.width) / 2
        case (true, false):
            return circle(aFrame, intersects: bFrame)
        case (false, true):
            return circle(bFrame, intersects: aFrame)
        case (false, false):
            return aFrame.intersection(bFrame).width > 0.5 && aFrame.intersection(bFrame).height > 0.5
        }
    }

    private static func circle(_ circle: CGRect, intersects rect: CGRect) -> Bool {
        let nearestX = min(max(circle.midX, rect.minX), rect.maxX)
        let nearestY = min(max(circle.midY, rect.minY), rect.maxY)
        return hypot(circle.midX - nearestX, circle.midY - nearestY) < circle.width / 2
    }
}
