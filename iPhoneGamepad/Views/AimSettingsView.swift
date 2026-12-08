import SwiftUI

/// Right-stick (camera and aim) response for the Standard Controller.
struct AimSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var speed: Double
    @Binding var curve: Double
    @Binding var deadZone: Double

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TuningSlider(
                        title: "Top speed", value: $speed, range: AimTuning.speedRange, step: 0.05,
                        format: { "\(Int(($0 * 100).rounded()))%" })
                    TuningSlider(
                        title: "Response curve", value: $curve, range: AimTuning.curveRange, step: 0.1,
                        format: { $0 <= 1.001 ? "Linear" : String(format: "%.1f", $0) })
                    TuningSlider(
                        title: "Dead zone", value: $deadZone, range: AimTuning.deadZoneRange, step: 0.01,
                        format: { "\(Int(($0 * 100).rounded()))%" })
                } header: {
                    Text("Right stick")
                } footer: {
                    Text(
                        "Top speed is the camera speed at full push. A higher curve keeps small thumb movements slow for fine aiming while a full push still turns fast. The dead zone ignores tiny movements around the center. The left stick is not affected."
                    )
                }
                Section {
                    Button("Use recommended (70%, curve 2.0, 5%)") { apply(.standard) }
                    Button("Use direct (100%, linear, 10%)") { apply(.direct) }
                } footer: {
                    Text(
                        "Direct is close to the original right stick. Games also have their own look and aim sensitivity and dead zone; lower those too if the camera is still fast."
                    )
                }
            }
            .navigationTitle("Camera and aim")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func apply(_ tuning: AimTuning) {
        speed = tuning.speed
        curve = tuning.curve
        deadZone = tuning.deadZone
    }
}
