import SwiftUI
import UIKit

/// One-tap switch between the Standard Controller and the Driving Cockpit, with both modes visible.
/// Switching releases all input (handled by the owner's `onChange(of: mode)`).
struct ControllerModeSwitch: View {
    @Binding var mode: ControllerMode
    var haptics: Bool
    @Namespace private var selection

    var body: some View {
        HStack(spacing: 2) {
            ForEach(ControllerMode.allCases, id: \.self) { option in
                Button {
                    guard option != mode else { return }
                    if haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                    withAnimation(.easeOut(duration: 0.2)) { mode = option }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: option.symbol).font(.system(size: 13, weight: .semibold))
                        Text(option.shortLabel).font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(option == mode ? Color.black : .white.opacity(0.75))
                    .padding(.horizontal, 12).frame(height: 32)
                    .background {
                        if option == mode {
                            Capsule().fill(Color.mint).matchedGeometryEffect(id: "selected", in: selection)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.label)
                .accessibilityAddTraits(option == mode ? .isSelected : [])
                .accessibilityIdentifier("gamepad.mode.\(option.rawValue)")
            }
        }
        .padding(2)
        .background(Capsule().fill(.white.opacity(0.08)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Controller mode")
        .accessibilityIdentifier("gamepad.mode")
    }
}
