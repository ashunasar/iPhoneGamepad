import SwiftUI
import UIKit

struct GamepadView: View {
    @EnvironmentObject private var gamepad: GamepadPeripheral
    @EnvironmentObject private var hostDiscovery: GamepadHostDiscovery
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(GamepadSettings.hapticsKey) private var haptics = true
    @AppStorage(GamepadSettings.forgivingKey) private var forgiving = false
    @AppStorage(GamepadSettings.controllerModeKey) private var mode = ControllerMode.standard
    @AppStorage(GamepadSettings.aimSpeedKey) private var aimSpeed = AimTuning.standard.speed
    @AppStorage(GamepadSettings.aimCurveKey) private var aimCurve = AimTuning.standard.curve
    @AppStorage(GamepadSettings.aimDeadZoneKey) private var aimDeadZone = AimTuning.standard.deadZone
    @State private var showAimSettings = false
    @State private var showConnection = false
    @State private var showEditor = false
    @State private var showDrivingSettings = false
    @StateObject private var profiles = DrivingProfileStore()
    @State private var monitor = DrivingMonitorModel()
    @State private var configuration = GamepadLayoutConfiguration.load()
    @State private var resetToken = 0
    @State private var oldIdleTimer = false

    private var connected: Bool { !gamepad.gamepadSubscribers.isEmpty }

    /// Motion sampling and cockpit input run only while gameplay is in front.
    private var cockpitActive: Bool {
        scenePhase == .active && !showConnection && !showDrivingSettings
    }

    private var aim: AimTuning { AimTuning(speed: aimSpeed, curve: aimCurve, deadZone: aimDeadZone) }

    var body: some View {
        ZStack(alignment: .top) {
            Group {
                switch mode {
                case .standard:
                    GamepadTouchSurface(
                        resetToken: resetToken, haptics: haptics, forgiving: forgiving, aim: aim,
                        configuration: configuration
                    ) { gamepad.sendGamepad($0) }
                case .cockpit:
                    DrivingTouchSurface(
                        resetToken: resetToken, isActive: cockpitActive, haptics: haptics, profile: profiles.selected,
                        monitor: monitor
                    ) { gamepad.sendGamepad($0) }
                }
            }
            .ignoresSafeArea()
            if mode == .cockpit && profiles.selected.showMonitor {
                DrivingMonitorOverlay(model: monitor, gamepad: gamepad)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 12).padding(.top, 4)
                    .allowsHitTesting(false)
            }
            HStack(spacing: 12) {
                Button {
                    showConnection = true
                } label: {
                    HStack(spacing: 7) {
                        Circle().fill(connected ? Color.mint : .orange).frame(width: 6, height: 6)
                        Text(connected ? "Connected" : "Connect").font(
                            .system(size: 12, weight: .semibold))
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                    }
                    .padding(.horizontal, 14).frame(height: 36)
                    .background(Capsule().fill(.white.opacity(0.06)))
                }
                .accessibilityIdentifier("gamepad.connection")
                Button(action: releaseAll) {
                    Image(systemName: "arrow.counterclockwise").font(.system(size: 15, weight: .medium))
                        .frame(width: 40, height: 40)
                }
                .accessibilityLabel("Release all controls")
                Menu {
                    Picker("Controller mode", selection: $mode) {
                        ForEach(ControllerMode.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: mode == .cockpit ? "steeringwheel" : "gamecontroller")
                            .font(.system(size: 12, weight: .semibold))
                        Text(mode.shortLabel).font(.system(size: 12, weight: .semibold))
                    }
                    .padding(.horizontal, 12).frame(height: 36)
                    .background(Capsule().fill(.white.opacity(0.06)))
                }
                .accessibilityLabel("Controller mode")
                .accessibilityValue(mode.label)
                .accessibilityIdentifier("gamepad.mode")
                if mode == .standard {
                    Button {
                        releaseAll()
                        showEditor = true
                    } label: {
                        Image(systemName: "slider.horizontal.3").frame(width: 40, height: 40)
                    }
                    .accessibilityLabel("Edit gamepad layout")
                    .accessibilityIdentifier("gamepad.editLayout")
                    Button {
                        releaseAll()
                        showAimSettings = true
                    } label: {
                        Image(systemName: "scope").frame(width: 40, height: 40)
                    }
                    .accessibilityLabel("Camera and aim settings")
                    .accessibilityIdentifier("gamepad.aimSettings")
                    Button {
                        releaseAll()
                        forgiving.toggle()
                    } label: {
                        Text(forgiving ? "Forgiving" : "Standard")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 12).frame(height: 36)
                            .background(
                                Capsule().fill(forgiving ? Color.mint.opacity(0.18) : .white.opacity(0.06)))
                    }
                    .accessibilityLabel("Forgiving touch mode")
                    .accessibilityValue(forgiving ? "On" : "Off")
                    .accessibilityIdentifier("gamepad.forgiving")
                } else {
                    Button {
                        releaseAll()
                        showDrivingSettings = true
                    } label: {
                        Image(systemName: "slider.horizontal.3").frame(width: 40, height: 40)
                    }
                    .accessibilityLabel("Driving settings, bindings, layout, and profiles")
                    .accessibilityIdentifier("cockpit.settings")
                }
            }
            .foregroundStyle(.white.opacity(0.85))
            .padding(.top, 8)
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .sheet(isPresented: $showConnection) {
            GamepadConnectionView().environmentObject(gamepad).environmentObject(hostDiscovery)
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showAimSettings, onDismiss: releaseAll) {
            AimSettingsView(speed: $aimSpeed, curve: $aimCurve, deadZone: $aimDeadZone)
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showDrivingSettings, onDismiss: releaseAll) {
            DrivingSettingsView(store: profiles).preferredColorScheme(.dark)
        }
        .fullScreenCover(isPresented: $showEditor, onDismiss: releaseAll) {
            GamepadLayoutEditor(draft: configuration) { updated in
                configuration = updated
                updated.save()
            }
        }
        .onChange(of: forgiving) { _ in releaseAll() }
        .onChange(of: mode) { _ in releaseAll() }
        .onChange(of: showConnection) { if $0 { releaseAll() } }
        .onChange(of: showDrivingSettings) { if $0 { releaseAll() } }
        .onChange(of: showAimSettings) { if $0 { releaseAll() } }
        .onChange(of: scenePhase) { if $0 != .active { releaseAll() } }
        .onChange(of: gamepad.gamepadSubscribers) { _ in releaseAll() }
        .onAppear {
            #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--layout-editor") { showEditor = true }
                if ProcessInfo.processInfo.arguments.contains("--cockpit") { mode = .cockpit }
            #endif
            oldIdleTimer = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            releaseAll()
            UIApplication.shared.isIdleTimerDisabled = oldIdleTimer
        }
    }

    private func releaseAll() {
        resetToken += 1
        gamepad.sendGamepad(.zero)
    }
}
