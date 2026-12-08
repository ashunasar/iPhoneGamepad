import CoreGraphics
import Foundation

/// Converts a finger's position on a pedal into an analog value from 0 to 1.
/// Travel is measured from the bottom edge (0) to the top edge (1): the fill meets the thumb.
/// No touch-force sensing is used.
struct PedalTuning: Codable, Equatable, Sendable {
    static let sensitivityRange = 0.5...2.0
    static let curveRange = 0.5...3.0
    static let endZoneRange = 0.0...0.25

    /// Gain after the curve. Above 1 reaches full value earlier; below 1 limits the maximum.
    var sensitivity = 1.0
    /// Response exponent: 1 is linear, above 1 gives finer control at light pressure.
    var curve = 1.0
    /// Travel at the bottom that reads as exactly 0, so a resting thumb sends nothing.
    var minimumTravel = 0.08
    /// Travel at the top that reads as exactly 1, so full value is easy to hold.
    var maximumZone = 0.12

    func value(forTravel travel: Double) -> Double {
        guard travel.isFinite else { return 0 }
        let t = max(0, min(1, travel))
        let low = Self.endZoneRange.clamp(minimumTravel)
        let high = Self.endZoneRange.clamp(maximumZone)
        guard t > low else { return 0 }
        guard t < 1 - high else { return min(1, Self.sensitivityRange.clamp(sensitivity)) }
        let normalized = (t - low) / (1 - low - high)
        return min(1, pow(normalized, Self.curveRange.clamp(curve)) * Self.sensitivityRange.clamp(sensitivity))
    }

    /// Bottom of the pedal is 0 travel; positions outside the frame clamp to the ends.
    static func travel(of point: CGPoint, in frame: CGRect) -> Double {
        guard frame.height > 0 else { return 0 }
        return max(0, min(1, Double((frame.maxY - point.y) / frame.height)))
    }
}
