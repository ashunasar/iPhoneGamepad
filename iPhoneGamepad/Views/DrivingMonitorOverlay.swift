import SwiftUI

/// Local controller input only. It is not vehicle telemetry and not a latency measurement.
struct DrivingMonitorSnapshot: Equatable, Sendable {
    var steering = 0.0
    var accelerator = 0.0
    var brake = 0.0
    var outputs: [String] = []
    var motion: String?
}

/// Updated by the cockpit at most ten times per second; only the overlay observes it.
@MainActor
final class DrivingMonitorModel: ObservableObject {
    @Published var snapshot = DrivingMonitorSnapshot()
}

/// Measures how many input notifications CoreBluetooth accepted per second.
@MainActor
final class ReportRateMeter {
    private var lastCount = 0
    private var lastDate: Date?
    private(set) var rate: Double?

    func sample(count: Int, at date: Date) -> Double? {
        guard let lastDate else {
            lastCount = count
            self.lastDate = date
            return nil
        }
        let elapsed = date.timeIntervalSince(lastDate)
        guard elapsed >= 0.4 else { return rate }
        rate = max(0, Double(count - lastCount) / elapsed)
        lastCount = count
        self.lastDate = date
        return rate
    }
}

struct DrivingMonitorOverlay: View {
    @ObservedObject var model: DrivingMonitorModel
    @ObservedObject var gamepad: GamepadPeripheral
    @State private var meter = ReportRateMeter()

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let snapshot = model.snapshot
            VStack(alignment: .leading, spacing: 1) {
                Text(
                    "LOCAL INPUT  ST \(signedPercent(snapshot.steering))  THR \(percent(snapshot.accelerator))  BRK \(percent(snapshot.brake))"
                )
                Text("BTN \(snapshot.outputs.isEmpty ? "none" : snapshot.outputs.joined(separator: " "))  ·  \(hostText)")
                Text("BT accepted \(rateText(at: context.date))  ·  host latency n/a")
                if let motion = snapshot.motion { Text("MOTION \(motion)") }
            }
            .font(.system(size: 9, weight: .medium, design: .monospaced))
            .foregroundStyle(.white.opacity(0.7))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 8).fill(.black.opacity(0.45)))
        }
        .frame(maxWidth: 230, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Input monitor")
    }

    private var hostText: String {
        let count = gamepad.gamepadSubscribers.count
        return count == 0 ? "no host subscribed" : "\(count) host\(count == 1 ? "" : "s") subscribed"
    }

    private func rateText(at date: Date) -> String {
        guard let rate = meter.sample(count: gamepad.inputNotificationsAccepted, at: date) else { return "—/s" }
        return "\(Int(rate.rounded()))/s"
    }

    private func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }

    private func signedPercent(_ value: Double) -> String {
        let rounded = Int((value * 100).rounded())
        return rounded > 0 ? "+\(rounded)%" : "\(rounded)%"
    }
}
