import SwiftUI

/// Opened from "Optimize Schedule" on the Schedule tab. Step 1: pick the day's hours
/// and activities. Step 2: compare the current schedule with the optimized one and
/// apply either. Nothing changes until a schedule is chosen.
struct OptimizeScheduleView: View {
    @ObservedObject var vm: AppViewModel
    let date: Date
    @Environment(\.dismiss) private var dismiss
    @State private var start: Int
    @State private var end: Int
    @State private var selectedIDs: Set<UUID>
    @State private var showingComparison = false
    /// Whether the day-hours dropdown is open. Starts closed, showing the hours.
    @State private var hoursExpanded = false

    init(vm: AppViewModel, date: Date) {
        self.vm = vm
        self.date = date
        let day = vm.schedule(for: date)
        _start = State(initialValue: day.start)
        _end = State(initialValue: day.end)
        // Start from exactly the activities on the day now; the user adds or removes from there.
        _selectedIDs = State(initialValue: Set(day.eligible.map(\.id)))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        withAnimation(.snappy) { hoursExpanded.toggle() }
                    } label: {
                        HStack {
                            Text("Day Hours").foregroundStyle(.primary)
                            Spacer()
                            Text("\(TimeParser.toString(start)) – \(TimeParser.toString(end))")
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .rotationEffect(.degrees(hoursExpanded ? 180 : 0))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(hoursExpanded ? "Hides the hour pickers" : "Shows the hour pickers")
                    if hoursExpanded {
                        TimeWheelPicker(title: "Start of day", minutes: $start)
                        TimeWheelPicker(title: "End of day", minutes: $end)
                    }
                } footer: {
                    if end <= start { Text("The end of the day must be after the start.").foregroundStyle(.orange) }
                }

                Section {
                    NavigationLink {
                        OptimizeActivityPicker(vm: vm, selectedIDs: $selectedIDs)
                    } label: {
                        LabeledContent("Activities", value: "\(selectedIDs.count) selected")
                    }
                } footer: {
                    Text("Choose the activities you'd like to fit into this day.")
                }

                Section {
                    Button {
                        showingComparison = true
                    } label: {
                        Text("Generate Optimal Schedule")
                            .font(.headline)
                            .foregroundStyle(Color.red.opacity(canGenerate ? 1 : 0.35))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Capsule().fill(Color.white))
                            .overlay(Capsule().strokeBorder(Color.red.opacity(canGenerate ? 1 : 0.35), lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    .disabled(!canGenerate)
                }
            }
            .navigationTitle("Optimize Schedule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .tint(.red)
            .navigationDestination(isPresented: $showingComparison) {
                ScheduleComparisonView(vm: vm, date: date, start: start, end: end, activityIDs: selectedIDs) {
                    dismiss()
                }
            }
        }
    }

    private var canGenerate: Bool { end > start && !selectedIDs.isEmpty }
}

/// Checklist of saved activities, like the Activities page, for choosing what to optimize.
private struct OptimizeActivityPicker: View {
    @ObservedObject var vm: AppViewModel
    @Binding var selectedIDs: Set<UUID>

    var body: some View {
        List {
            Section {
                ForEach(vm.orderedCatalog) { record in
                    let isOn = selectedIDs.contains(record.id)
                    Button {
                        if isOn { selectedIDs.remove(record.id) } else { selectedIDs.insert(record.id) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(isOn ? Color.accentColor : .secondary)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(record.name).foregroundStyle(.primary)
                                Text(record.detailText).font(.caption).foregroundStyle(.secondary)
                                Text(record.recurrenceText).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(isOn ? "Included" : "Not included")
                }
            } footer: {
                Text("\(selectedIDs.count) selected. Fixed-time activities keep their times; flexible ones are placed to get the most priority into your day.")
            }
        }
        .overlay {
            if vm.catalog.isEmpty {
                ContentUnavailableView("No saved activities", systemImage: "list.bullet",
                                       description: Text("Create activities from Home → Activities first."))
            }
        }
        .navigationTitle("Activities")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Select All") { selectedIDs = Set(vm.catalog.map(\.id)) }
                    Button("Select None") { selectedIDs = [] }
                } label: { Label("Select", systemImage: "checklist") }
            }
        }
    }
}

/// Side-by-side current vs optimized schedule. Tapping one makes it the day's schedule.
private struct ScheduleComparisonView: View {
    @ObservedObject var vm: AppViewModel
    let date: Date
    let start: Int
    let end: Int
    let activityIDs: Set<UUID>
    let onApplied: () -> Void
    @State private var applyError: String?

    var body: some View {
        let current = vm.schedule(for: date)
        let optimized = vm.previewSchedule(for: date, start: start, end: end, activityIDs: activityIDs)
        if Self.isAlreadyOptimal(current: current, optimized: optimized) {
            alreadyOptimalMessage
        } else {
            comparison(current: current, optimized: optimized)
        }
    }

    /// The current schedule is already optimal when, for the same hours, the optimizer
    /// would schedule exactly the activities that are scheduled now.
    static func isAlreadyOptimal(current: AppViewModel.DaySchedule, optimized: AppViewModel.DaySchedule) -> Bool {
        guard let now = current.schedule, let best = optimized.schedule else { return false }
        func names(_ result: ScheduleResult) -> Set<String> { Set(result.intervals.flatMap { $0.activities.map(\.name) }) }
        return current.start == optimized.start && current.end == optimized.end
            && names(now) == names(best) && now.totalValue >= best.totalValue
    }

    private var alreadyOptimalMessage: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 64))
                .foregroundStyle(Color.goalsLime)
                .accessibilityHidden(true)
            Text("Your current schedule is optimal!")
                .font(.title2.bold())
                .foregroundStyle(Color.goalsLime)
                .multilineTextAlignment(.center)
            Text("For all selected activities, your current schedule maximizes the potential value of your day.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: onApplied) {
                Text("Return to Schedule")
                    .font(.headline)
                    .foregroundStyle(Color.red)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Capsule().fill(Color.white))
                    .overlay(Capsule().strokeBorder(Color.red, lineWidth: 2))
            }
            .buttonStyle(.plain)
            .padding(.top, 8)
            Spacer()
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Optimize Schedule")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func comparison(current: AppViewModel.DaySchedule, optimized: AppViewModel.DaySchedule) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Tap a schedule to use it for \(date.formatted(date: .abbreviated, time: .omitted)).")
                    .font(.subheadline).foregroundStyle(.secondary)
                HStack(alignment: .top, spacing: 10) {
                    scheduleCard(title: "Current", day: current, color: .blue) {
                        // Keeping the current schedule changes nothing.
                        onApplied()
                    }
                    scheduleCard(title: "Optimized", day: optimized, color: .goalsLime) {
                        if vm.applySchedulePlan(on: date, start: start, end: end, activityIDs: activityIDs) {
                            onApplied()
                        } else {
                            applyError = vm.errorMessage; vm.errorMessage = nil
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Compare Schedules")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Couldn't Apply Schedule", isPresented: Binding(get: { applyError != nil }, set: { if !$0 { applyError = nil } })) {
            Button("OK") { applyError = nil }
        } message: { Text(applyError ?? "") }
    }

    private func scheduleCard(title: String, day: AppViewModel.DaySchedule, color: Color,
                              action: @escaping () -> Void) -> some View {
        let scheduled = day.schedule?.intervals.filter { !$0.activities.isEmpty } ?? []
        let scheduledNames = Set(scheduled.flatMap { $0.activities.map(\.name) })
        let skipped = day.eligible.filter { !scheduledNames.contains($0.record.name) }
        let points = scheduledPoints(day, names: scheduledNames)
        return Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.headline).foregroundStyle(color == .goalsLime ? Color.black : color)
                Text("\(TimeParser.toString(day.start)) – \(TimeParser.toString(day.end))")
                    .font(.caption).foregroundStyle(.secondary)
                if day.schedule != nil {
                    Text("\(scheduled.count) activities · \(points) priority pts")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                Divider()
                if let error = day.error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                } else if scheduled.isEmpty {
                    Text("Nothing scheduled").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(scheduled) { interval in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(interval.start)–\(interval.end)")
                                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            Text(interval.activities.map(\.name).joined(separator: ", "))
                                .font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if !skipped.isEmpty && day.schedule != nil {
                    Divider()
                    Text("Didn't fit: " + skipped.map(\.record.name).joined(separator: ", "))
                        .font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Text(title == "Current" ? "Keep this" : "Use this")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(color.opacity(title == "Current" ? 0.25 : 1)))
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(uiColor: .secondarySystemGroupedBackground)))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(color, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .disabled(title == "Optimized" && day.schedule == nil)
        .accessibilityHint(title == "Current" ? "Keeps the current schedule" : "Makes this the day's schedule")
    }

    /// Priority points scheduled (flexible activities' priorities; fixed/required count by the Settings value).
    private func scheduledPoints(_ day: AppViewModel.DaySchedule, names: Set<String>) -> Int {
        day.eligible.filter { names.contains($0.record.name) }.reduce(0) { total, entry in
            if case .flexible(_, let value, let required) = entry.record.details, !required { return total + (value ?? 5) }
            return total + vm.requiredActivityPoints
        }
    }
}
