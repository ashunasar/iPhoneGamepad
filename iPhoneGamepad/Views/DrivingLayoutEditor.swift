import SwiftUI
import UIKit

/// Moves and resizes cockpit controls. Saved separately from the Standard Controller layout.
/// Gameplay input is neutral while editing.
struct DrivingLayoutEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: DrivingProfile
    var onSave: (DrivingLayoutConfiguration) -> Void
    @State private var tool = GamepadEditTool.move
    @State private var selected: DrivingTarget? = nil

    private var targets: [DrivingTarget] {
        DrivingLayout(bounds: .zero, profile: draft).targets
    }

    var body: some View {
        ZStack(alignment: .top) {
            DrivingTouchSurface(
                resetToken: 0, isActive: false, haptics: false, profile: draft, editTool: tool,
                selectedTarget: selected,
                onEdit: { configuration, target in
                    draft.layout = configuration
                    selected = target
                }, onReport: { _ in }
            )
            .ignoresSafeArea()
            VStack(spacing: 5) {
                HStack(spacing: 16) {
                    Button("Cancel") { dismiss() }
                    Picker("Edit action", selection: $tool) {
                        ForEach(GamepadEditTool.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented).frame(width: 156)
                    Menu {
                        Picker("Control", selection: $selected) {
                            ForEach(targets, id: \.self) { Text(title(for: $0)).tag(Optional($0)) }
                        }
                        Button("Smaller") { resize(by: -0.1) }.disabled(selected == nil)
                        Button("Larger") { resize(by: 0.1) }.disabled(selected == nil)
                        Button("Reset this control") {
                            if let selected { draft.layout.placements.removeValue(forKey: selected.key) }
                        }
                        .disabled(selected == nil)
                    } label: {
                        Text(selected.map(title(for:)) ?? "Select").fontWeight(.semibold)
                        Image(systemName: "chevron.down").font(.caption2)
                    }
                    .frame(minWidth: 80)
                    Button("Reset all") { draft.layout.placements = [:] }
                    Button("Save") {
                        onSave(draft.layout)
                        dismiss()
                    }
                    .fontWeight(.bold)
                }
                .font(.system(size: 13)).frame(height: 40)
                .padding(.horizontal, 16)
                .background(.ultraThinMaterial, in: Capsule())
                Text(
                    tool == .move
                        ? "Drag a control to move it. Inputs are paused."
                        : "Drag right or up to enlarge; left or down to shrink."
                )
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.65))
                .allowsHitTesting(false)
            }
            .padding(.top, 4)
        }
        .tint(.mint)
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
    }

    private func title(for target: DrivingTarget) -> String {
        switch target {
        case .wheel: "Wheel"
        case .steeringStick: "Steering stick"
        case .lookStick: "Look stick"
        case .brake: "Brake"
        case .accelerator: "Accelerator"
        case .calibrate: "Center button"
        case .action(let id): draft.actions.first(where: { $0.id == id })?.title ?? "Action"
        }
    }

    private func resize(by delta: CGFloat) {
        guard let selected else { return }
        if var placement = draft.layout.placements[selected.key] {
            placement.scale = min(
                DrivingLayout.scaleRange.upperBound, max(DrivingLayout.scaleRange.lowerBound, placement.scale + delta))
            draft.layout.placements[selected.key] = placement
            return
        }
        // Resolve the default center in the same safe area the cockpit surface uses.
        guard
            let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .flatMap(\.windows).first(where: \.isKeyWindow)
        else { return }
        let bounds = window.bounds.inset(by: window.safeAreaInsets).insetBy(dx: 12, dy: 10)
        guard let frame = DrivingLayout(bounds: bounds, profile: draft).frames[selected] else { return }
        draft.layout.place(selected, center: CGPoint(x: frame.midX, y: frame.midY), scale: 1 + delta, in: bounds)
    }
}
