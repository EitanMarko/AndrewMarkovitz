import SwiftUI

/// Opened from the gear button on the Home screen.
struct SettingsView: View {
    @ObservedObject var vm: AppViewModel
    @State private var name: String

    init(vm: AppViewModel) {
        self.vm = vm
        _name = State(initialValue: vm.username)
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            Section {
                TextField("Your name", text: $name)
                    .textContentType(.givenName)
                    // Names aren't dictionary words; autocorrect would "fix" them as you leave.
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    // Clearing the field leaves it empty; show the saved name again when done.
                    .onSubmit { if trimmedName.isEmpty { name = vm.username } }
            } header: { Text("Name") } footer: {
                Text(trimmedName.isEmpty
                     ? "Type a name. Your Home greeting keeps \(vm.username.isEmpty ? "saying Welcome" : "your current name") until you do."
                     : "Changes save as you type. This name appears in your Home greeting.")
            }

            Section {
                NavigationLink(value: AppRoute.dayHours) {
                    LabeledContent {
                        Text(vm.activeDayRange)
                    } label: {
                        Label("Day Hours", systemImage: "sun.max").foregroundStyle(.primary)
                    }
                }
            } header: { Text("Your day") } footer: {
                Text("The start and end of your day. Your schedule is built within these hours.")
            }

            Section {
                Picker("Time format", selection: Binding(
                    get: { vm.uses24HourTime },
                    set: { vm.setUses24HourTime($0) }
                )) {
                    Text("12-hour").tag(false)
                    Text("24-hour").tag(true)
                }
                .pickerStyle(.segmented)
            } header: { Text("Time format") } footer: {
                Text(vm.uses24HourTime ? "Times look like 14:30." : "Times look like 2:30 PM.")
            }

            TrackingProgressSections(vm: vm)
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        // Every change is saved right away. An empty name isn't saved, so the
        // Home greeting never goes blank.
        .onChange(of: name) { _, _ in
            if !trimmedName.isEmpty && trimmedName != vm.username { vm.setUsername(trimmedName) }
        }
        .onDisappear { if trimmedName.isEmpty { name = vm.username } }
    }

}

/// The "Tracking progress" and "Priority points" settings. Shown in Settings (from
/// Home) and in Tracking Settings (from the Progress tab); both edit the same saved values.
struct TrackingProgressSections: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        Section {
            Picker("Measure progress by", selection: Binding(
                get: { vm.progressMeasure },
                set: { vm.setProgressMeasure($0) }
            )) {
                ForEach(ProgressMeasure.allCases) { measure in
                    Text(measure.title).tag(measure)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } header: { Text("Tracking progress") } footer: {
            Text(vm.progressMeasure.explanation + (vm.progressMeasure == .task ? "" : " Goals use Priority Percentage."))
        }

        if vm.progressMeasure != .task {
            Section {
                Stepper(value: Binding(
                    get: { vm.requiredActivityPoints },
                    set: { vm.setRequiredActivityPoints($0) }
                ), in: 0...10) {
                    LabeledContent("Required & fixed-time activities",
                                   value: "\(vm.requiredActivityPoints) \(vm.requiredActivityPoints == 1 ? "point" : "points")")
                }
            } header: { Text("Priority points") } footer: {
                Text("Flexible activities are worth their priority (1–10). Required and fixed-time activities have no priority, so they're worth this many points. Set it to 0 to leave them out of Priority Percentage.")
            }
        }
    }
}

/// Opened from the gear button on the Progress tab.
struct TrackingSettingsView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        Form { TrackingProgressSections(vm: vm) }
            .navigationTitle("Tracking Settings")
            .navigationBarTitleDisplayMode(.inline)
    }
}
