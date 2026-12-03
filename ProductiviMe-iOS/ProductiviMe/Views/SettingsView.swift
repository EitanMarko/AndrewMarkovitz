import SwiftUI

/// Opened from the gear button on the Home screen.
struct SettingsView: View {
    @ObservedObject var vm: AppViewModel
    @State private var name: String
    @State private var nameSaved = false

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
                    .submitLabel(.done)
                    .onSubmit(saveName)
                Button("Save Name", action: saveName)
                    .disabled(trimmedName == vm.username)
                if nameSaved {
                    Label("Name saved", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
            } header: { Text("Name") } footer: {
                Text("This name appears in your Home greeting.")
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
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: name) { _, _ in nameSaved = false }
    }

    private func saveName() {
        guard !trimmedName.isEmpty else { return }
        vm.setUsername(trimmedName)
        nameSaved = true
    }
}
