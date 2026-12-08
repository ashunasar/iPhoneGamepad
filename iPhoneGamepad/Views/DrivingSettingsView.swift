import SwiftUI

/// Settings, bindings, layout, and profiles for the cockpit. Gameplay is neutral while this is open.
struct DrivingSettingsView: View {
    @ObservedObject var store: DrivingProfileStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: DrivingProfile
    @State private var showLayoutEditor = false

    init(store: DrivingProfileStore) {
        _store = ObservedObject(wrappedValue: store)
        _draft = State(initialValue: store.selected)
    }

    var body: some View {
        NavigationStack {
            Form {
                profileSection
                steeringSection
                if draft.steeringSource == .wheel { wheelSection }
                if draft.steeringSource == .motion { motionSection }
                pedalSection(title: "Accelerator", tuning: $draft.accelerator)
                pedalSection(title: "Brake", tuning: $draft.brake)
                actionsSection
                layoutSection
                feedbackSection
                notesSection
            }
            .navigationTitle("Driving settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .onChange(of: draft) { store.update($0) }
        .onChange(of: store.selected.id) { _ in draft = store.selected }
        .fullScreenCover(isPresented: $showLayoutEditor) {
            DrivingLayoutEditor(draft: draft) { draft.layout = $0 }
        }
    }

    // MARK: Sections

    private var profileSection: some View {
        Section {
            Picker(
                "Profile",
                selection: Binding(get: { store.selected.id }, set: { store.select($0) })
            ) {
                ForEach(store.profiles) { Text($0.name).tag($0.id) }
            }
            NavigationLink("Manage profiles") { DrivingProfilesView(store: store) }
        } footer: {
            Text(
                "Starter profiles are suggested configurations, not verified game compatibility. Changes save automatically."
            )
        }
    }

    private var steeringSection: some View {
        Section {
            Picker("Source", selection: $draft.steeringSource) {
                ForEach(SteeringSource.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            TuningSlider(
                title: "Sensitivity", value: $draft.steering.sensitivity, range: SteeringTuning.sensitivityRange,
                step: 0.05, format: { String(format: "%.2f×", $0) })
            TuningSlider(
                title: "Dead zone", value: $draft.steering.deadZone, range: SteeringTuning.deadZoneRange, step: 0.01,
                format: percent)
            TuningSlider(
                title: "Response curve", value: $draft.steering.linearity, range: SteeringTuning.linearityRange,
                step: 0.05, format: { String(format: "%.2f", $0) })
            Toggle("Invert direction", isOn: $draft.steering.inverted)
        } header: {
            Text("Steering")
        } footer: {
            Text(
                "Steering is sent on the left stick's X axis. Curve 1 is linear; higher values give finer control near center. Sensitivity above 1 reaches full lock sooner; below 1 limits maximum lock. No steering assist is applied."
            )
        }
    }

    private var wheelSection: some View {
        Section {
            TuningSlider(
                title: "Rotation range", value: $draft.wheel.rotationDegrees, range: WheelTuning.rotationRange,
                step: 30, format: { "\(Int($0))° (±\(Int($0 / 2))°)" })
            TuningSlider(
                title: "Return to center", value: $draft.wheel.returnSpeed, range: WheelTuning.returnSpeedRange,
                step: 30, format: { "\(Int($0))°/s" })
        } header: {
            Text("On-screen wheel")
        } footer: {
            Text(
                "Rotation range is lock to lock: 540° means 270° each way from center. Lifting your finger returns the wheel at the return speed; a cancelled touch centers it at once."
            )
        }
    }

    private var motionSection: some View {
        Section {
            TuningSlider(
                title: "Travel for full lock", value: $draft.motion.travelDegrees, range: MotionTuning.travelRange,
                step: 1, format: { "±\(Int($0))°" })
            TuningSlider(
                title: "Smoothing", value: $draft.motion.smoothing, range: MotionTuning.smoothingRange, step: 0.005,
                format: { $0 == 0 ? "Off" : "\(Int(($0 * 1000).rounded())) ms" })
        } header: {
            Text("Motion steering")
        } footer: {
            Text(
                "Turn the phone like a wheel. Set the center with the cockpit's center button while holding the phone comfortably. Steering stays neutral after an interruption until the phone is back near center, and switching landscape orientation requires a new center. More smoothing reduces jitter but adds delay."
            )
        }
    }

    private func pedalSection(title: String, tuning: Binding<PedalTuning>) -> some View {
        Section {
            TuningSlider(
                title: "Sensitivity", value: tuning.sensitivity, range: PedalTuning.sensitivityRange, step: 0.05,
                format: { String(format: "%.2f×", $0) })
            TuningSlider(
                title: "Response curve", value: tuning.curve, range: PedalTuning.curveRange, step: 0.05,
                format: { String(format: "%.2f", $0) })
            TuningSlider(
                title: "Resting zone (bottom)", value: tuning.minimumTravel, range: PedalTuning.endZoneRange,
                step: 0.01, format: percent)
            TuningSlider(
                title: "Full zone (top)", value: tuning.maximumZone, range: PedalTuning.endZoneRange, step: 0.01,
                format: percent)
        } header: {
            Text(title)
        } footer: {
            Text(
                title == "Brake"
                    ? "Brake is sent on the left trigger. Slide up the pedal for more; the bottom zone reads 0 and the top zone reads full. No brake assist is applied."
                    : "Accelerator is sent on the right trigger. Values come from finger position, not touch force."
            )
        }
    }

    private var actionsSection: some View {
        Section {
            ForEach($draft.actions) { $slot in
                NavigationLink {
                    DrivingActionEditor(slot: $slot)
                } label: {
                    HStack {
                        Text(slot.title)
                        Spacer()
                        Text("\(slot.output.label) · \(slot.behavior.label.components(separatedBy: " ").first ?? "")")
                            .font(.caption).foregroundStyle(slot.output == .unbound ? Color.orange : .secondary)
                    }
                }
            }
            .onDelete { draft.actions.remove(atOffsets: $0) }
            .onMove { draft.actions.move(fromOffsets: $0, toOffset: $1) }
            Menu("Add action") {
                ForEach(DrivingAction.allCases, id: \.self) { action in
                    Button(action.label) {
                        draft.actions.append(DrivingActionSlot(action: action, output: .unbound, behavior: .tap))
                    }
                }
            }
            .disabled(draft.actions.count >= DrivingProfile.maximumActions)
            ForEach(DrivingBindingValidator.issues(for: draft.actions)) { issue in
                Label(issue.message, systemImage: issue.severity == .warning ? "exclamationmark.triangle" : "info.circle")
                    .font(.footnote)
                    .foregroundStyle(issue.severity == .warning ? Color.orange : .secondary)
            }
        } header: {
            HStack {
                Text("Action buttons")
                Spacer()
                EditButton().font(.caption)
            }
        } footer: {
            Text(
                "Each button sends one of the controller's existing outputs; more buttons do not create more controller inputs. Up to \(DrivingProfile.maximumActions) buttons. Bind matching controls in the game."
            )
        }
    }

    private var layoutSection: some View {
        Section {
            Picker(
                "Hand",
                selection: Binding(
                    get: { draft.layout.leftHanded },
                    set: { draft.layout = DrivingLayoutConfiguration(leftHanded: $0, placements: [:]) })
            ) {
                Text("Right-handed").tag(false)
                Text("Left-handed").tag(true)
            }
            Toggle("Camera look stick (right stick)", isOn: $draft.lookStick)
            Button("Edit layout…") { showLayoutEditor = true }
            Button("Reset layout", role: .destructive) { draft.layout.placements = [:] }
                .disabled(draft.layout.placements.isEmpty)
        } header: {
            Text("Layout")
        } footer: {
            Text(
                "Right-handed puts the pedals (or the accelerator, when steering by motion) on the right. Changing hand resets custom positions. Wheel steering with both pedals uses three fingers; motion steering leaves both thumbs on the pedals."
            )
        }
    }

    private var feedbackSection: some View {
        Section {
            Toggle("Haptic feedback", isOn: $draft.hapticsEnabled)
            TuningSlider(
                title: "Haptic intensity", value: $draft.hapticIntensity, range: 0.1...1, step: 0.05, format: percent
            )
            .disabled(!draft.hapticsEnabled)
            Toggle("Show live input monitor", isOn: $draft.showMonitor)
        } header: {
            Text("Feedback")
        } footer: {
            Text(
                "Haptics play once per touch, never continuously, and also follow Touch feedback in Connect & settings. The monitor shows local input, connection state, and how many reports iOS accepted for sending per second; end-to-end latency to the host or game is not measured."
            )
        }
    }

    private var notesSection: some View {
        Section("Setup notes") {
            TextField("Notes", text: $draft.notes, axis: .vertical)
                .font(.footnote)
                .lineLimit(3...12)
        }
    }

    private func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }
}

/// Labeled slider with its current value.
struct TuningSlider: View {
    var title: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var step: Double
    var format: (Double) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(format(value)).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range, step: step)
                .accessibilityLabel(title)
                .accessibilityValue(format(value))
        }
    }
}

struct DrivingActionEditor: View {
    @Binding var slot: DrivingActionSlot

    var body: some View {
        Form {
            Section("Action") {
                Picker("Action", selection: $slot.action) {
                    ForEach(DrivingAction.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                if slot.action == .custom {
                    TextField("Name", text: $slot.customName)
                        .onChange(of: slot.customName) { name in
                            if name.count > DrivingActionSlot.maximumNameLength {
                                slot.customName = String(name.prefix(DrivingActionSlot.maximumNameLength))
                            }
                        }
                }
            }
            Section {
                Picker("Output", selection: $slot.output) {
                    ForEach(ControllerOutput.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            } header: {
                Text("Controller binding")
            } footer: {
                Text(
                    "Leave an action unbound if you don't know the game's control for it, rather than guessing. Reverse varies by game: some reverse by holding the brake, others need a gear or a dedicated binding."
                )
            }
            Section {
                Picker("Behavior", selection: $slot.behavior) {
                    ForEach(ActionBehavior.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            } header: {
                Text("Interaction")
            } footer: {
                Text(slot.behavior.explanation)
            }
        }
        .navigationTitle(slot.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct DrivingProfilesView: View {
    @ObservedObject var store: DrivingProfileStore
    @State private var renaming: DrivingProfile? = nil
    @State private var newName = ""

    var body: some View {
        List {
            Section {
                ForEach(store.profiles) { profile in
                    Button {
                        store.select(profile.id)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.name).foregroundStyle(.primary)
                                Text(profile.template.map { "Based on \($0.name) template" } ?? "Custom profile")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if profile.id == store.selected.id {
                                Image(systemName: "checkmark").foregroundStyle(.mint)
                            }
                        }
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) { store.delete(profile.id) }
                        Button("Duplicate") { store.duplicate(profile.id) }.tint(.blue)
                    }
                    .contextMenu {
                        Button("Rename") {
                            newName = profile.name
                            renaming = profile
                        }
                        Button("Duplicate") { store.duplicate(profile.id) }
                        Button("Delete", role: .destructive) { store.delete(profile.id) }
                    }
                }
            } footer: {
                Text("Swipe for duplicate and delete; touch and hold to rename.")
            }
            Section("New profile from template") {
                ForEach(DrivingTemplate.allCases, id: \.self) { template in
                    Button(template.name) { store.add(from: template) }
                }
            }
        }
        .navigationTitle("Profiles")
        .alert(
            "Rename profile",
            isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
        ) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Save") {
                if let renaming { store.rename(renaming.id, to: newName) }
                renaming = nil
            }
        }
    }
}
