import Foundation

/// HOGP payload excludes the report ID; the characteristic's Report Reference supplies it.
struct GamepadReport: Sendable, Equatable {
    static let reportID: UInt8 = 1
    static let axisLimit: Int16 = 32767
    static let triggerLimit: UInt16 = 1023
    var buttons: UInt16 = 0
    /// Clockwise from up (0...7); 8 is the HID null/centered value.
    var hat: UInt8 = 8
    /// Full wire resolution, -32767...32767 with 0 neutral; positive X is right, positive Y is down.
    var leftXValue: Int16 = 0
    var leftYValue: Int16 = 0
    var rightXValue: Int16 = 0
    var rightYValue: Int16 = 0
    /// Full wire resolution, 0...1023 (10-bit). The two triggers are independent fields.
    var leftTriggerValue: UInt16 = 0
    var rightTriggerValue: UInt16 = 0

    static let zero = GamepadReport()

    init(
        buttons: UInt16 = 0, hat: UInt8 = 8, leftX: Int8 = 0, leftY: Int8 = 0, rightX: Int8 = 0,
        rightY: Int8 = 0, leftTrigger: UInt8 = 0, rightTrigger: UInt8 = 0
    ) {
        self.buttons = buttons
        self.hat = hat
        self.leftX = leftX
        self.leftY = leftY
        self.rightX = rightX
        self.rightY = rightY
        self.leftTrigger = leftTrigger
        self.rightTrigger = rightTrigger
    }

    // 8-bit accessors used by the touch gamepad. Setting them produces exactly the
    // wire values of the original 8-bit encoder.
    var leftX: Int8 {
        get { Self.coarse(leftXValue) }
        set { leftXValue = Self.wide(newValue) }
    }
    var leftY: Int8 {
        get { Self.coarse(leftYValue) }
        set { leftYValue = Self.wide(newValue) }
    }
    var rightX: Int8 {
        get { Self.coarse(rightXValue) }
        set { rightXValue = Self.wide(newValue) }
    }
    var rightY: Int8 {
        get { Self.coarse(rightYValue) }
        set { rightYValue = Self.wide(newValue) }
    }
    var leftTrigger: UInt8 {
        get { Self.coarse(leftTriggerValue) }
        set { leftTriggerValue = Self.wide(newValue) }
    }
    var rightTrigger: UInt8 {
        get { Self.coarse(rightTriggerValue) }
        set { rightTriggerValue = Self.wide(newValue) }
    }

    /// Normalized -1...1 to the full-resolution axis value.
    static func axisValue(_ normalized: Double) -> Int16 {
        guard normalized.isFinite else { return 0 }
        return Int16((max(-1, min(1, normalized)) * Double(axisLimit)).rounded())
    }

    /// Normalized 0...1 to the full-resolution trigger value.
    static func triggerValue(_ normalized: Double) -> UInt16 {
        guard normalized.isFinite else { return 0 }
        return UInt16((max(0, min(1, normalized)) * Double(triggerLimit)).rounded())
    }

    /// Known Xbox BLE layout lets macOS select its supported controller driver.
    var data: Data {
        var bytes: [UInt8] = []
        func append16(_ value: UInt16) {
            bytes.append(UInt8(truncatingIfNeeded: value))
            bytes.append(UInt8(value >> 8))
        }
        for axis in [leftXValue, leftYValue, rightXValue, rightYValue] {
            let clamped = max(-Int(Self.axisLimit), min(Int(Self.axisLimit), Int(axis)))
            append16(UInt16(clamped + 32768))
        }
        append16(min(leftTriggerValue, Self.triggerLimit))
        append16(min(rightTriggerValue, Self.triggerLimit))
        bytes.append(hat < 8 ? hat + 1 : 0)
        // UI's logical button order -> the gaps in Xbox's button usage map.
        let mapping = [0, 1, 3, 4, 6, 7, 8, 9, 10, 11, 13, 14, 12]
        var mapped: UInt16 = 0
        for (source, target) in mapping.enumerated() where buttons & (1 << source) != 0 {
            mapped |= 1 << target
        }
        append16(mapped)
        bytes.append(0)  // Share button
        return Data(bytes)
    }

    /// True when `next` releases a button or D-pad direction that `previous` presses.
    /// Works on encoded input reports (hat byte 12, button bytes 13–14); other data never matches.
    static func releasesPress(from previous: Data, to next: Data) -> Bool {
        guard previous.count >= 15, next.count >= 15 else { return false }
        let old = Array(previous)
        let new = Array(next)
        if old[12] != 0 && old[12] != new[12] { return true }
        return old[13] & ~new[13] != 0 || old[14] & ~new[14] != 0
    }

    /// Smallest reversal that counts as a turning point: about 1.6% of an axis, 1.6% of a trigger.
    static let axisTurnThreshold = 1024
    static let triggerTurnThreshold = 16

    /// True when `waiting` must reach the host even though a newer state `next` exists, because
    /// replacing it would erase something the host never saw:
    /// - a press (button or D-pad) that `next` releases,
    /// - a release between two presses of the same button or D-pad direction, or
    /// - an analog turning point: a stick axis or trigger that moved noticeably from `previous`
    ///   and then reversed, such as the peak of a quick steering flick.
    /// `previous` is the state before `waiting` (queued or last accepted for sending), if known.
    static func mustDeliver(_ waiting: Data, before next: Data, after previous: Data?) -> Bool {
        guard waiting.count >= 15, next.count >= 15 else { return false }
        if releasesPress(from: waiting, to: next) { return true }
        guard let previous, previous.count >= 15 else { return false }
        let p = Array(previous)
        let w = Array(waiting)
        let n = Array(next)
        if p[13] & n[13] & ~w[13] != 0 || p[14] & n[14] & ~w[14] != 0 { return true }
        if p[12] != 0 && w[12] != p[12] && n[12] == p[12] { return true }
        func field(_ bytes: [UInt8], _ index: Int) -> Int { Int(bytes[index]) | Int(bytes[index + 1]) << 8 }
        for (offset, threshold) in [
            (0, axisTurnThreshold), (2, axisTurnThreshold), (4, axisTurnThreshold), (6, axisTurnThreshold),
            (8, triggerTurnThreshold), (10, triggerTurnThreshold),
        ] {
            let towardWaiting = field(w, offset) - field(p, offset)
            let towardNext = field(n, offset) - field(w, offset)
            if abs(towardWaiting) >= threshold && towardWaiting.signum() * towardNext.signum() < 0 { return true }
        }
        return false
    }

    mutating func setButton(_ number: Int, pressed: Bool) {
        guard (1...16).contains(number) else { return }
        let mask = UInt16(1) << (number - 1)
        if pressed { buttons |= mask } else { buttons &= ~mask }
    }

    private static func wide(_ value: Int8) -> Int16 {
        Int16(Int(max(-127, value)) * Int(axisLimit) / 127)
    }

    private static func coarse(_ value: Int16) -> Int8 {
        let clamped = max(-Double(axisLimit), min(Double(axisLimit), Double(value)))
        return Int8((clamped * 127 / Double(axisLimit)).rounded())
    }

    private static func wide(_ value: UInt8) -> UInt16 {
        UInt16(UInt32(value) * UInt32(triggerLimit) / 255)
    }

    private static func coarse(_ value: UInt16) -> UInt8 {
        UInt8((Double(min(value, triggerLimit)) * 255 / Double(triggerLimit)).rounded())
    }
}
