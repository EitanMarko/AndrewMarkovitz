import SwiftUI
import Charts

struct ProductivityProgressView: View {
    @ObservedObject var vm: AppViewModel
    // The time range the user wants to view. Each part is saved on the device, so the
    // range survives switching tabs, leaving the app, and force-quitting it.
    // 0 means that part is left empty. The default range is 7 days.
    @AppStorage("progressRangeDays") private var rangeDays = 7
    @AppStorage("progressRangeWeeks") private var rangeWeeks = 0
    @AppStorage("progressRangeMonths") private var rangeMonths = 0
    @AppStorage("progressRangeYears") private var rangeYears = 0
    @State private var selectedDate: Date?
    @State private var showingAtLeastOneHint = false
    /// Whether the time range options are open. Starts closed.
    @State private var rangeExpanded = false
    @Environment(\.scenePhase) private var scenePhase

    private enum RangeUnit: CaseIterable {
        case days, weeks, months, years
        var title: String {
            switch self {
            case .days: "Days"
            case .weeks: "Weeks"
            case .months: "Months"
            case .years: "Years"
            }
        }
        var limit: Int { self == .days ? 1000 : 100 }
    }

    private func value(_ unit: RangeUnit) -> Int {
        switch unit {
        case .days: rangeDays
        case .weeks: rangeWeeks
        case .months: rangeMonths
        case .years: rangeYears
        }
    }

    /// Sets one part of the range, clamped to its limit. A change that would leave
    /// every part empty is refused, because at least one must be filled in.
    private func setValue(_ newValue: Int, for unit: RangeUnit) {
        let clamped = min(max(newValue, 0), unit.limit)
        let othersEmpty = RangeUnit.allCases.filter { $0 != unit }.allSatisfy { value($0) == 0 }
        if clamped == 0 && othersEmpty {
            showingAtLeastOneHint = true
            return
        }
        showingAtLeastOneHint = false
        switch unit {
        case .days: rangeDays = clamped
        case .weeks: rangeWeeks = clamped
        case .months: rangeMonths = clamped
        case .years: rangeYears = clamped
        }
    }

    /// The number of calendar days covered, counting back from today (today included).
    private var range: Int {
        let today = calendar.startOfDay(for: vm.today)
        var components = DateComponents()
        components.day = -rangeDays
        components.weekOfYear = -rangeWeeks
        components.month = -rangeMonths
        components.year = -rangeYears
        guard let start = calendar.date(byAdding: components, to: today),
              let span = calendar.dateComponents([.day], from: start, to: today).day else { return 7 }
        return max(span, 1)
    }

    /// "1 year, 2 months and 3 days" style description of the chosen range.
    private var rangeDescription: String {
        let parts: [(Int, String)] = [(rangeYears, "year"), (rangeMonths, "month"), (rangeWeeks, "week"), (rangeDays, "day")]
        let words = parts.filter { $0.0 > 0 }.map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }
        return words.formatted(.list(type: .and))
    }
    @State private var showingDateSearch = false
    @State private var lookupDate = Date()
    private let calendar = Calendar.autoupdatingCurrent

    private struct PlotPoint: Identifiable {
        let id: String
        let date: Date
        let percentage: Double
        let segment: Int
    }

    var body: some View {
        let days = vm.progressDays(count: range)
        let summary = ProgressSummary(days: days)
        let selected = vm.progress(on: selectedDate ?? vm.today)
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 12) {
                    Button {
                        withAnimation(.snappy) { rangeExpanded.toggle() }
                        if !rangeExpanded {
                            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        }
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("Time range").font(.headline).foregroundStyle(.primary)
                            if !rangeExpanded {
                                Text(rangeDescription)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.down")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .rotationEffect(.degrees(rangeExpanded ? 180 : 0))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(rangeDescription)
                    .accessibilityHint(rangeExpanded ? "Hides the time range options" : "Shows the time range options")

                    if rangeExpanded {
                        ForEach(RangeUnit.allCases, id: \.self) { unit in
                            rangeRow(unit)
                            if unit != .years { Divider() }
                        }
                        Text(showingAtLeastOneHint
                             ? "At least one of days, weeks, months, or years must be filled in."
                             : "Fill in any combination. Leave a field empty or at 0 to skip it.")
                            .font(.caption)
                            .foregroundStyle(showingAtLeastOneHint ? Color.orange : .secondary)
                    }
                }
                .padding(16)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))

                VStack(alignment: .leading, spacing: 8) {
                    Text("Completion rate").font(.headline).foregroundStyle(.secondary)
                    Text(summary.percentage.map { String(format: "%.0f%%", $0) } ?? "—")
                        .font(.system(size: 48, weight: .bold, design: .rounded)).monospacedDigit()
                    Text("\(summary.completed) of \(summary.scheduled) scheduled activities completed")
                        .font(.subheadline).foregroundStyle(.secondary)
                    let onlyDays = rangeWeeks == 0 && rangeMonths == 0 && rangeYears == 0
                    Text("Across the last \(rangeDescription)\(onlyDays ? "" : " (\(range.formatted()) days)") · Today is still in progress")
                        .font(.caption).foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 16) {
                    Text("Daily completion").font(.headline)
                    if days.contains(where: { $0.percentage != nil }) {
                        completionChart(days)
                        Text("Touch the graph to inspect a day.").font(.caption).foregroundStyle(.secondary)
                    } else {
                        ContentUnavailableView("No progress to chart yet", systemImage: "chart.xyaxis.line",
                            description: Text("Schedule activities and mark them complete. Your daily completion percentage will appear here."))
                            .frame(minHeight: 230)
                    }
                    HStack {
                        Text("Selected day").font(.subheadline.weight(.semibold))
                        Spacer()
                        Button {
                            lookupDate = selected.date
                            showingDateSearch = true
                        } label: { Label("Find a Day", systemImage: "magnifyingglass") }
                        .font(.subheadline)
                    }
                    selectedDay(selected)
                    if !days.contains(where: { $0.id == selected.id }) {
                        Text("This date is outside the graph's selected range.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(20)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))

                VStack(alignment: .leading, spacing: 8) {
                    Text("How it's calculated").font(.subheadline.weight(.semibold))
                    Text("Completed activities ÷ scheduled activities × 100. Each activity counts equally. Activities that didn't fit are excluded. The period total combines activity counts across recorded days.")
                    Text("Gaps mean no activities, an unresolved schedule, or no recorded data. Future dates are excluded. Past results are saved so later changes to your activity bank don't erase your progress.")
                }
                .font(.footnote).foregroundStyle(.secondary)


            }
            .padding(20)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Progress")
        .onAppear { vm.refreshIfNeeded() }
        .onChange(of: range) { _, _ in selectedDate = nil }
        // Leaving the app (including before it's swiped away): finish any typing and
        // write the range to disk right away so it can't be lost.
        .onChange(of: scenePhase) { _, phase in
            guard phase != .active else { return }
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            UserDefaults.standard.synchronize()
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
        }
        .sheet(isPresented: $showingDateSearch) {
            NavigationStack {
                ScrollView {
                    VStack(spacing: 16) {
                        DatePicker("Find a day", selection: $lookupDate, in: ...Date(), displayedComponents: .date)
                            .datePickerStyle(.graphical)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Choose a date to see its saved completion percentage and activity counts, including dates outside the graph's range.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .padding()
                }
                .navigationTitle("Find a Day")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showingDateSearch = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Show Progress") {
                            selectedDate = calendar.startOfDay(for: lookupDate)
                            showingDateSearch = false
                        }
                    }
                }
            }
            .presentationDetents([.large])
        }
    }

    private func rangeRow(_ unit: RangeUnit) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(unit.title).font(.subheadline.weight(.semibold))
                Text("Up to \(unit.limit)").font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            TextField("0", value: Binding(
                get: { value(unit) == 0 ? nil : value(unit) },
                set: { setValue($0 ?? 0, for: unit) }
            ), format: .number)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .frame(width: 64)
                .padding(.vertical, 6)
                .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityLabel("Number of \(unit.title.lowercased())")
            Stepper(unit.title, value: Binding(
                get: { value(unit) },
                set: { setValue($0, for: unit) }
            ), in: 0...unit.limit)
                .labelsHidden()
        }
    }

    private func completionChart(_ days: [ProgressDay]) -> some View {
        let points = plotPoints(days)
        let first = days.first!.date
        // About 5 labels across the axis for any range; every day for a week or less.
        let tickSpacing = range <= 7 ? 1 : max(1, Int((Double(range) / 5).rounded(.up)))
        // Dots on every day get slow and cluttered over long ranges, so only the line is drawn.
        let showsDots = range <= 120
        let ticks = days.enumerated().compactMap { index, day in index % tickSpacing == 0 ? day.date : nil }
        let end = calendar.date(byAdding: .day, value: 1, to: days.last!.date)!
        return Chart {
            ForEach(points) { point in
                LineMark(x: .value("Date", point.date, unit: .day),
                         y: .value("Completed", point.percentage),
                         series: .value("Recorded stretch", point.segment))
                    .foregroundStyle(Color.accentColor).lineStyle(StrokeStyle(lineWidth: 2.5))
                PointMark(x: .value("Date", point.date, unit: .day), y: .value("Completed", point.percentage))
                    .foregroundStyle(Color.accentColor).symbolSize(showsDots ? (range <= 7 ? 45 : 20) : 0)
                    .accessibilityLabel(point.date.formatted(date: .abbreviated, time: .omitted))
                    .accessibilityValue(String(format: "%.0f percent completed", point.percentage))
            }
            if let selectedDate, days.contains(where: { calendar.isDate($0.date, inSameDayAs: selectedDate) }) {
                RuleMark(x: .value("Selected day", selectedDate, unit: .day))
                    .foregroundStyle(.secondary.opacity(0.4)).lineStyle(StrokeStyle(dash: [4, 4]))
            }
        }
        .chartYScale(domain: 0...100)
        .chartXScale(domain: first...end)
        .chartXSelection(value: $selectedDate)
        .chartLegend(.hidden)
        .chartYAxis {
            AxisMarks(position: .leading, values: [0, 25, 50, 75, 100]) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let percent = value.as(Int.self) { Text("\(percent)%") }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: ticks) { _ in
                AxisValueLabel(format: range <= 7 ? .dateTime.weekday(.abbreviated)
                               : range <= 365 ? .dateTime.month(.abbreviated).day()
                               : .dateTime.month(.abbreviated).year())
            }
        }
        .frame(height: 240)
    }

    private func plotPoints(_ days: [ProgressDay]) -> [PlotPoint] {
        var segment = 0
        return days.compactMap { day in
            guard let percentage = day.percentage else { segment += 1; return nil }
            return PlotPoint(id: day.id, date: day.date, percentage: percentage, segment: segment)
        }
    }

    private func selectedDay(_ day: ProgressDay) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(day.date.formatted(date: .abbreviated, time: .omitted)).font(.subheadline.weight(.semibold))
                Text(dayDescription(day)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(day.percentage.map { String(format: "%.0f%%", $0) } ?? "—").font(.title2.bold()).monospacedDigit()
        }
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
    }

    private func dayDescription(_ day: ProgressDay) -> String {
        guard let result = day.result else { return "No recorded data" }
        if result.hasConflict { return "Schedule needs attention" }
        if result.scheduledCount == 0 { return "No scheduled activities" }
        let suffix = calendar.isDate(day.date, inSameDayAs: vm.today) ? " · In progress" : ""
        return "\(result.completedCount) of \(result.scheduledCount) completed\(suffix)"
    }
}
