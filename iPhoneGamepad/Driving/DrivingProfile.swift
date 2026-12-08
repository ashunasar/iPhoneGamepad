import CoreGraphics
import Foundation

enum SteeringSource: String, Codable, CaseIterable, Sendable {
    case wheel, motion, stick

    var label: String {
        switch self {
        case .wheel: "On-screen wheel"
        case .motion: "Motion (turn the phone)"
        case .stick: "Left analog stick"
        }
    }
}

/// Cockpit layout choice plus any moved/resized controls (normalized, like the gamepad layout).
struct DrivingLayoutConfiguration: Codable, Equatable, Sendable {
    var leftHanded = false
    var placements: [String: GamepadLayoutConfiguration.Placement] = [:]

    mutating func place(_ target: DrivingTarget, center: CGPoint, scale: CGFloat, in bounds: CGRect) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        placements[target.key] = GamepadLayoutConfiguration.Placement(
            x: (center.x - bounds.minX) / bounds.width, y: (center.y - bounds.minY) / bounds.height, scale: scale)
    }
}

/// Everything a game needs: steering, pedals, bindings, layout, feedback, and setup notes.
/// Starter profiles are suggested configurations, not verified game compatibility.
struct DrivingProfile: Codable, Equatable, Identifiable, Sendable {
    static let maximumActions = 12
    static let maximumNameLength = 32

    var id = UUID()
    var name: String
    var template: DrivingTemplate?
    var steeringSource: SteeringSource = .motion
    var steering = SteeringTuning()
    var wheel = WheelTuning()
    var motion = MotionTuning()
    var accelerator = PedalTuning()
    var brake = PedalTuning()
    var actions: [DrivingActionSlot] = []
    var lookStick = false
    var layout = DrivingLayoutConfiguration()
    var hapticsEnabled = true
    var hapticIntensity = 0.6
    var showMonitor = false
    var notes = ""

    enum CodingKeys: String, CodingKey {
        case id, name, template, steeringSource, steering, wheel, motion, accelerator, brake, actions
        case lookStick, layout, hapticsEnabled, hapticIntensity, showMonitor, notes
    }

    /// Clamps every setting into its supported range and repairs identifiers.
    func validated() -> DrivingProfile {
        var profile = self
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.name = trimmed.isEmpty ? "Driving profile" : String(trimmed.prefix(Self.maximumNameLength))
        profile.steering.sensitivity = SteeringTuning.sensitivityRange.clamp(steering.sensitivity)
        profile.steering.deadZone = SteeringTuning.deadZoneRange.clamp(steering.deadZone)
        profile.steering.linearity = SteeringTuning.linearityRange.clamp(steering.linearity)
        profile.wheel.rotationDegrees = WheelTuning.rotationRange.clamp(wheel.rotationDegrees)
        profile.wheel.returnSpeed = WheelTuning.returnSpeedRange.clamp(wheel.returnSpeed)
        profile.motion.travelDegrees = MotionTuning.travelRange.clamp(motion.travelDegrees)
        profile.motion.smoothing = MotionTuning.smoothingRange.clamp(motion.smoothing)
        profile.accelerator = Self.validated(accelerator)
        profile.brake = Self.validated(brake)
        profile.hapticIntensity = (0.0...1.0).clamp(hapticIntensity)
        var seen = Set<UUID>()
        profile.actions = actions.prefix(Self.maximumActions).map { original in
            var slot = original.validated()
            if !seen.insert(slot.id).inserted {
                slot.id = UUID()
                seen.insert(slot.id)
            }
            return slot
        }
        profile.layout.placements = layout.placements.filter { _, placement in
            placement.x.isFinite && placement.y.isFinite && placement.scale.isFinite
        }
        return profile
    }

    private static func validated(_ pedal: PedalTuning) -> PedalTuning {
        var result = pedal
        result.sensitivity = PedalTuning.sensitivityRange.clamp(pedal.sensitivity)
        result.curve = PedalTuning.curveRange.clamp(pedal.curve)
        result.minimumTravel = PedalTuning.endZoneRange.clamp(pedal.minimumTravel)
        result.maximumZone = PedalTuning.endZoneRange.clamp(pedal.maximumZone)
        return result
    }
}

extension DrivingProfile {
    /// Missing or malformed fields (for example from an older version) fall back to defaults
    /// instead of discarding the whole profile.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = DrivingProfile(name: "Driving profile")
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? defaults.name
        template = try? c.decode(DrivingTemplate.self, forKey: .template)
        steeringSource = (try? c.decode(SteeringSource.self, forKey: .steeringSource)) ?? defaults.steeringSource
        steering = (try? c.decode(SteeringTuning.self, forKey: .steering)) ?? defaults.steering
        wheel = (try? c.decode(WheelTuning.self, forKey: .wheel)) ?? defaults.wheel
        motion = (try? c.decode(MotionTuning.self, forKey: .motion)) ?? defaults.motion
        accelerator = (try? c.decode(PedalTuning.self, forKey: .accelerator)) ?? defaults.accelerator
        brake = (try? c.decode(PedalTuning.self, forKey: .brake)) ?? defaults.brake
        actions = (try? c.decode([DrivingActionSlot].self, forKey: .actions)) ?? defaults.actions
        lookStick = (try? c.decode(Bool.self, forKey: .lookStick)) ?? defaults.lookStick
        layout = (try? c.decode(DrivingLayoutConfiguration.self, forKey: .layout)) ?? defaults.layout
        hapticsEnabled = (try? c.decode(Bool.self, forKey: .hapticsEnabled)) ?? defaults.hapticsEnabled
        hapticIntensity = (try? c.decode(Double.self, forKey: .hapticIntensity)) ?? defaults.hapticIntensity
        showMonitor = (try? c.decode(Bool.self, forKey: .showMonitor)) ?? defaults.showMonitor
        notes = (try? c.decode(String.self, forKey: .notes)) ?? defaults.notes
    }
}

/// Editable starting points. Bindings are suggestions until tested with the game.
enum DrivingTemplate: String, Codable, CaseIterable, Sendable {
    case gtaV, euroTruckSimulator2, americanTruckSimulator, beamNG, genericRacing

    var name: String {
        switch self {
        case .gtaV: "GTA V"
        case .euroTruckSimulator2: "Euro Truck Simulator 2"
        case .americanTruckSimulator: "American Truck Simulator"
        case .beamNG: "BeamNG.drive"
        case .genericRacing: "Generic Racing"
        }
    }

    func makeProfile() -> DrivingProfile {
        func slot(_ action: DrivingAction, _ output: ControllerOutput, _ behavior: ActionBehavior, _ name: String = "")
            -> DrivingActionSlot
        {
            DrivingActionSlot(action: action, customName: name, output: output, behavior: behavior)
        }
        var profile = DrivingProfile(name: name, template: self)
        switch self {
        case .gtaV:
            profile.steering = SteeringTuning(sensitivity: 1.1, deadZone: 0.03, linearity: 1.3)
            profile.actions = [
                slot(.handbrake, .rightBumper, .hold),
                slot(.horn, .leftStickClick, .hold),
                slot(.lookBack, .rightStickClick, .hold),
                slot(.camera, .view, .tap),
                slot(.headlights, .unbound, .tap),
                slot(.reverse, .unbound, .hold),
                slot(.pause, .menu, .tap),
            ]
            profile.notes = """
                Suggested setup, not verified in-game. Commonly documented GTA V controller defaults: steer with \
                the left stick, accelerate RT, brake/reverse LT (hold the brake while stopped to reverse, so Reverse \
                is left unbound), handbrake RB, horn L3, look behind R3, change camera View, pause Menu. Check \
                Settings > Controls and bind Headlights once you confirm its control.
                This Mac runs GTA V through Wine. Wine's input layer, not macOS Game Controller, delivers the \
                controller to the game: first confirm Wine lists an Xbox-compatible controller (run `wine control \
                joy.cpl` in the same prefix) and that the game shows controller prompts.
                """
        case .euroTruckSimulator2, .americanTruckSimulator:
            profile.steering = SteeringTuning(sensitivity: 1, deadZone: 0.02, linearity: 1.6)
            profile.motion.travelDegrees = 45
            profile.wheel.rotationDegrees = 900
            profile.accelerator.curve = 1.2
            profile.brake.curve = 1.4
            profile.actions = [
                slot(.gearUp, .rightBumper, .tap),
                slot(.gearDown, .leftBumper, .tap),
                slot(.handbrake, .a, .tap, "Parking brake"),
                slot(.horn, .leftStickClick, .hold),
                slot(.leftIndicator, .dpadLeft, .tap),
                slot(.rightIndicator, .dpadRight, .tap),
                slot(.hazards, .dpadDown, .tap),
                slot(.headlights, .dpadUp, .tap),
                slot(.camera, .view, .tap),
                slot(.reverse, .unbound, .tap),
                slot(.pause, .menu, .tap),
            ]
            profile.notes = """
                Suggested setup, not verified in-game. Controller bindings in this game are configurable: in \
                Options > Controls, bind each action to the button printed on its cockpit button (for example \
                Parking brake = A). Bind steering to the left stick and, if you shape steering here, keep the \
                game's own non-linearity low to avoid double curves. Reverse: with automatic transmission, shift \
                down from neutral, or bind Reverse yourself. Confirm whether you run the native macOS version or \
                another environment, since controller forwarding can differ.
                """
        case .beamNG:
            profile.steering = SteeringTuning(sensitivity: 1, deadZone: 0.02, linearity: 1.4)
            profile.actions = [
                slot(.gearUp, .rightBumper, .tap),
                slot(.gearDown, .leftBumper, .tap),
                slot(.handbrake, .a, .hold),
                slot(.horn, .leftStickClick, .hold),
                slot(.leftIndicator, .dpadLeft, .tap),
                slot(.rightIndicator, .dpadRight, .tap),
                slot(.hazards, .dpadDown, .tap),
                slot(.headlights, .dpadUp, .tap),
                slot(.camera, .view, .tap),
                slot(.reverse, .unbound, .tap),
                slot(.pause, .menu, .tap),
            ]
            profile.notes = """
                Suggested setup, not verified in-game. In Options > Controls > Bindings, bind each action to the \
                button printed on its cockpit button. BeamNG.drive is not known to have a native macOS version; \
                when it runs through Wine/CrossOver, a VM, or cloud streaming, controller forwarding and bindings \
                depend on that environment. Verify recognition there first.
                """
        case .genericRacing:
            profile.steering = SteeringTuning(sensitivity: 1, deadZone: 0.02, linearity: 1.2)
            profile.actions = [
                slot(.gearUp, .rightBumper, .tap),
                slot(.gearDown, .leftBumper, .tap),
                slot(.handbrake, .a, .hold),
                slot(.lookBack, .rightStickClick, .hold),
                slot(.camera, .view, .tap),
                slot(.horn, .leftStickClick, .hold),
                slot(.reverse, .unbound, .tap),
                slot(.pause, .menu, .tap),
            ]
            profile.notes =
                "A common console-racing layout. Check the game's controller bindings and match or remap them."
        }
        return profile.validated()
    }
}

/// Versioned on-disk form. Unreadable data falls back to the starter profiles; individual
/// malformed profiles are dropped rather than discarding the rest.
struct DrivingProfileArchive: Codable, Equatable, Sendable {
    static let currentVersion = 1

    var version = DrivingProfileArchive.currentVersion
    var profiles: [DrivingProfile]
    var selectedID: UUID?

    enum CodingKeys: String, CodingKey {
        case version, profiles, selectedID
    }

    static var starter: DrivingProfileArchive {
        let profiles = DrivingTemplate.allCases.map { $0.makeProfile() }
        return DrivingProfileArchive(profiles: profiles, selectedID: profiles.first?.id)
    }

    /// `recovered` is true when stored data existed but could not be read.
    static func load(from data: Data?) -> (archive: DrivingProfileArchive, recovered: Bool) {
        guard let data else { return (starter, false) }
        guard let decoded = try? JSONDecoder().decode(DrivingProfileArchive.self, from: data),
            !decoded.profiles.isEmpty
        else { return (starter, true) }
        return (decoded.validated(), false)
    }

    func encoded() -> Data? { try? JSONEncoder().encode(self) }

    var selected: DrivingProfile {
        profiles.first { $0.id == selectedID } ?? profiles.first ?? DrivingTemplate.genericRacing.makeProfile()
    }

    func validated() -> DrivingProfileArchive {
        var seen = Set<UUID>()
        var repaired = profiles.map { original -> DrivingProfile in
            var profile = original.validated()
            if !seen.insert(profile.id).inserted {
                profile.id = UUID()
                seen.insert(profile.id)
            }
            return profile
        }
        if repaired.isEmpty { repaired = Self.starter.profiles }
        let selection = repaired.contains { $0.id == selectedID } ? selectedID : repaired.first?.id
        return DrivingProfileArchive(version: Self.currentVersion, profiles: repaired, selectedID: selection)
    }

    mutating func select(_ id: UUID) {
        if profiles.contains(where: { $0.id == id }) { selectedID = id }
    }

    mutating func update(_ profile: DrivingProfile) {
        guard let index = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
        profiles[index] = profile.validated()
    }

    @discardableResult
    mutating func add(from template: DrivingTemplate) -> UUID {
        var profile = template.makeProfile()
        profile.name = uniqueName(template.name)
        profiles.append(profile)
        selectedID = profile.id
        return profile.id
    }

    @discardableResult
    mutating func duplicate(_ id: UUID) -> UUID? {
        guard let source = profiles.first(where: { $0.id == id }) else { return nil }
        var copy = source
        copy.id = UUID()
        copy.name = uniqueName("\(source.name) copy")
        copy.actions = source.actions.map { slot in
            var fresh = slot
            fresh.id = UUID()
            return fresh
        }
        // Custom positions are keyed by action ID; carry them over to the new IDs.
        var placements = source.layout.placements
        for (old, new) in zip(source.actions, copy.actions) {
            if let placement = placements.removeValue(forKey: DrivingTarget.action(old.id).key) {
                placements[DrivingTarget.action(new.id).key] = placement
            }
        }
        copy.layout.placements = placements
        copy = copy.validated()
        profiles.append(copy)
        selectedID = copy.id
        return copy.id
    }

    /// Returns false for an empty name.
    @discardableResult
    mutating func rename(_ id: UUID, to name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = profiles.firstIndex(where: { $0.id == id }) else { return false }
        profiles[index].name = String(trimmed.prefix(DrivingProfile.maximumNameLength))
        return true
    }

    /// Deleting the last profile replaces it with a fresh Generic Racing profile.
    mutating func delete(_ id: UUID) {
        profiles.removeAll { $0.id == id }
        if profiles.isEmpty { profiles = [DrivingTemplate.genericRacing.makeProfile()] }
        if !profiles.contains(where: { $0.id == selectedID }) { selectedID = profiles.first?.id }
    }

    private func uniqueName(_ base: String) -> String {
        let names = Set(profiles.map(\.name))
        guard names.contains(base) else { return String(base.prefix(DrivingProfile.maximumNameLength)) }
        var index = 2
        while names.contains("\(base) \(index)") { index += 1 }
        return String("\(base) \(index)".prefix(DrivingProfile.maximumNameLength))
    }
}

extension DrivingProfileArchive {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? c.decode(Int.self, forKey: .version)) ?? Self.currentVersion
        profiles = try c.decode([LossyProfile].self, forKey: .profiles).compactMap(\.profile)
        selectedID = try? c.decode(UUID.self, forKey: .selectedID)
    }

    private struct LossyProfile: Decodable {
        var profile: DrivingProfile?
        init(from decoder: Decoder) throws { profile = try? DrivingProfile(from: decoder) }
    }
}
