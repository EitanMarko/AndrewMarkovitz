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

    /// Days the graph covers, counting back from today (today included).
    private var range: Int { chosenRange }

    /// When Find a Day widened the range: the day it was widened for, the
    /// range it was widened to, and the range before, so it can be undone.
    private struct Widening {
        let day: Date
        let days: Int
        let previous: [Int] // years, months, weeks, days
    }
    @State private var widening: Widening?

    /// Graph length that puts `daysAgo` (0 = today) a quarter of the way in, so a
    /// quarter of the graph comes before it and the rest runs up to today.
    static func expandedRange(toShowDaysAgo daysAgo: Int) -> Int {
        let selectedToToday = daysAgo + 1
        let before = Int((Double(selectedToToday) / 3).rounded(.up)) // before ÷ total ≥ 25%
        return selectedToToday + before
    }

    /// The user's chosen range in days, counting back from today (today included).
    private var chosenRange: Int { span(years: rangeYears, months: rangeMonths, weeks: rangeWeeks, days: rangeDays) }

    /// Days covered by a years/months/weeks/days range ending today.
    private func span(years: Int, months: Int, weeks: Int, days: Int) -> Int {
        max(exactSpan(years: years, months: months, weeks: weeks, days: days), 1)
    }

    private func exactSpan(years: Int, months: Int, weeks: Int, days: Int) -> Int {
        let today = calendar.startOfDay(for: vm.today)
        var components = DateComponents()
        components.day = -days
        components.weekOfYear = -weeks
        components.month = -months
        components.year = -years
        guard let start = calendar.date(byAdding: components, to: today),
              let span = calendar.dateComponents([.day], from: start, to: today).day else { return 7 }
        return span
    }

    /// Splits a number of days into years, months, weeks and days that cover exactly
    /// that many days back from today, within each field's limit.
    private func components(coveringDays requested: Int) -> [Int] {
        // The longest range the fields allow is 100 years.
        let target = min(requested, exactSpan(years: RangeUnit.years.limit, months: 0, weeks: 0, days: 0))
        let today = calendar.startOfDay(for: vm.today)
        let start = calendar.date(byAdding: .day, value: -target, to: today)!
        let parts = calendar.dateComponents([.year, .month, .day], from: start, to: today)
        var years = min(parts.year ?? 0, RangeUnit.years.limit)
        var months = parts.month ?? 0
        var days = parts.day ?? 0
        // Months counted forward from the start can differ by a day or two from
        // months counted back from today, so correct the day count exactly.
        days += target - exactSpan(years: years, months: months, weeks: 0, days: days)
        if days < 0 { // borrow a month
            months -= 1
            days = target - exactSpan(years: years, months: months, weeks: 0, days: 0)
        }
        if months < 0 { years -= 1; months += 12 }
        days = max(days, 0)
        return [years, months, days / 7, days % 7]
    }

    private func applyRange(_ parts: [Int]) {
        rangeYears = parts[0]; rangeMonths = parts[1]; rangeWeeks = parts[2]; rangeDays = parts[3]
        if parts.allSatisfy({ $0 == 0 }) { rangeDays = 7 }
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
        let mode: ScoringMode
    }

    /// Graph lines switched on when the measure is "Both". Never empty.
    @State private var visibleLines: Set<ScoringMode> = [.task, .priority]

    /// The measures shown as numbers, in display order.
    private var measuredModes: [ScoringMode] {
        switch vm.progressMeasure {
        case .task: [.task]
        case .priority: [.priority]
        case .both: [.task, .priority]
        }
    }

    /// The measures drawn on the graph.
    private var chartedModes: [ScoringMode] {
        vm.progressMeasure == .both ? measuredModes.filter(visibleLines.contains) : measuredModes
    }

    private func color(_ mode: ScoringMode) -> Color {
        mode == .task ? .accentColor : .goalsLime
    }

    /// Switching off the only visible line switches the other one on, so the graph is never empty.
    private func toggleLine(_ mode: ScoringMode) {
        if visibleLines.contains(mode) {
            visibleLines.remove(mode)
            if visibleLines.isEmpty { visibleLines = Set(ScoringMode.allModes).subtracting([mode]) }
        } else {
            visibleLines.insert(mode)
        }
    }

    var body: some View {
        let days = vm.progressDays(count: range)
        let scorings = Dictionary(uniqueKeysWithValues: measuredModes.map { ($0, vm.scoring($0)) })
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
                    HStack(alignment: .top, spacing: 24) {
                        ForEach(measuredModes, id: \.self) { mode in
                            let summary = ProgressSummary(days: days, scoring: scorings[mode]!)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(mode == .task ? "Task completion" : "Priority completion")
                                    .font(.headline).foregroundStyle(.secondary)
                                Text(summary.percentage.map { String(format: "%.0f%%", $0) } ?? "—")
                                    .font(.system(size: measuredModes.count > 1 ? 40 : 48, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(measuredModes.count > 1 ? color(mode) : .primary)
                                Text(mode == .task
                                     ? "\(summary.completed) of \(summary.scheduled) activities completed"
                                     : "\(summary.completed) of \(summary.scheduled) priority points earned")
                                    .font(.subheadline).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    let onlyDays = rangeWeeks == 0 && rangeMonths == 0 && rangeYears == 0
                    Text("Across the last \(rangeDescription)\(onlyDays ? "" : " (\(range.formatted()) days)") · Today is still in progress")
                        .font(.caption).foregroundStyle(.secondary)
                    if let widening {
                        Text("Widened to show \(widening.day.formatted(date: .abbreviated, time: .omitted)).")
                            .font(.caption).foregroundStyle(.secondary)
                        Button("Undo") {
                            withAnimation(.snappy) {
                                self.widening = nil
                                applyRange(widening.previous)
                                selectedDate = nil
                            }
                        }
                        .font(.caption.weight(.semibold))
                    }
                }

                VStack(alignment: .leading, spacing: 16) {
                    Text("Daily completion").font(.headline)
                    if vm.progressMeasure == .both {
                        HStack(spacing: 10) {
                            ForEach(measuredModes, id: \.self) { mode in
                                let isOn = visibleLines.contains(mode)
                                Button { withAnimation(.snappy) { toggleLine(mode) } } label: {
                                    Label(mode.shortTitle, systemImage: isOn ? "checkmark.circle.fill" : "circle")
                                        .font(.subheadline.weight(.semibold))
                                        .padding(.horizontal, 12).padding(.vertical, 6)
                                        .foregroundStyle(isOn ? Color.white : color(mode))
                                        .background(Capsule().fill(isOn ? color(mode) : color(mode).opacity(0.12)))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(mode.shortTitle) line")
                                .accessibilityValue(isOn ? "Shown" : "Hidden")
                            }
                        }
                    }
                    if chartedModes.contains(where: { mode in days.contains { $0.percentage(using: scorings[mode]!) != nil } }) {
                        completionChart(days, scorings: scorings)
                        Text(usesWeeklyAverages
                             ? "Each point is a weekly average. Touch the graph to inspect a day."
                             : "Touch the graph to inspect a day.").font(.caption).foregroundStyle(.secondary)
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
                    selectedDay(selected, scorings: scorings)
                    if !days.contains(where: { $0.id == selected.id }) {
                        Text("This date is outside the graph's selected range.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(20)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))



            }
            .padding(20)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Progress")
        .onAppear { vm.refreshIfNeeded() }
        // Changing the range yourself drops any temporary widening and selection.
        .onChange(of: chosenRange) { _, newRange in
            // Keep the selection when Find a Day itself just widened the range.
            if newRange == widening?.days { return }
            widening = nil
            selectedDate = nil
        }
        // Leaving the app (including before it's swiped away): finish any typing and
        // write the range to disk right away so it can't be lost.
        .onChange(of: scenePhase) { _, phase in
            guard phase != .active else { return }
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            UserDefaults.standard.synchronize()
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                NavigationLink(value: AppRoute.trackingSettings) {
                    Label("Tracking Settings", systemImage: "gearshape")
                }
            }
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
                            let picked = calendar.startOfDay(for: lookupDate)
                            let today = calendar.startOfDay(for: vm.today)
                            let daysAgo = max(0, calendar.dateComponents([.day], from: picked, to: today).day ?? 0)
                            withAnimation(.snappy) {
                                // Widen the saved range only when the day is older than it.
                                if daysAgo >= chosenRange {
                                    let parts = components(coveringDays: Self.expandedRange(toShowDaysAgo: daysAgo))
                                    let days = span(years: parts[0], months: parts[1], weeks: parts[2], days: parts[3])
                                    widening = Widening(day: picked, days: days,
                                                        previous: [rangeYears, rangeMonths, rangeWeeks, rangeDays])
                                    applyRange(parts)
                                }
                                selectedDate = picked
                            }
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

    private func completionChart(_ days: [ProgressDay], scorings: [ScoringMode: ProgressScoring]) -> some View {
        let points = chartedModes.flatMap { plotPoints(days, scoring: scorings[$0]!) }
        let first = days.first!.date
        // About 5 labels across the axis for any range; every day for a week or less.
        let tickSpacing = range <= 7 ? 1 : max(1, Int((Double(range) / 5).rounded(.up)))
        // Dots on every day get slow and cluttered over long ranges, so only the line is drawn.
        let showsDots = points.count / max(chartedModes.count, 1) <= 120
        let ticks = days.enumerated().compactMap { index, day in index % tickSpacing == 0 ? day.date : nil }
        let end = calendar.date(byAdding: .day, value: 1, to: days.last!.date)!
        return Chart {
            ForEach(points) { point in
                LineMark(x: .value("Date", point.date, unit: .day),
                         y: .value("Completed", point.percentage),
                         series: .value("Recorded stretch", "\(point.mode.shortTitle)-\(point.segment)"))
                    .foregroundStyle(color(point.mode)).lineStyle(StrokeStyle(lineWidth: 2.5))
                PointMark(x: .value("Date", point.date, unit: .day), y: .value("Completed", point.percentage))
                    .foregroundStyle(color(point.mode)).symbolSize(showsDots ? (range <= 7 ? 45 : 20) : 0)
                    .accessibilityLabel("\(point.mode.shortTitle), \(point.date.formatted(date: .abbreviated, time: .omitted))")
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

    /// Ranges longer than this are drawn as weekly averages so trends are readable.
    private static let weeklyAverageThreshold = 120
    private var usesWeeklyAverages: Bool { range > Self.weeklyAverageThreshold }

    private func plotPoints(_ days: [ProgressDay], scoring: ProgressScoring) -> [PlotPoint] {
        var segment = 0
        if usesWeeklyAverages {
            // Weeks are counted back from today, so the last point always ends today.
            // A week's value is its completed points ÷ scheduled points (not an average
            // of daily percentages), matching how the totals above are calculated.
            let weeks = stride(from: days.count, to: 0, by: -7).map { end in Array(days[max(0, end - 7)..<end]) }.reversed()
            return weeks.compactMap { week in
                let summary = ProgressSummary(days: week, scoring: scoring)
                guard let percentage = summary.percentage else { segment += 1; return nil }
                let middle = week[week.count / 2]
                return PlotPoint(id: "\(scoring.mode.shortTitle)-week-\(week[0].id)", date: middle.date,
                                 percentage: percentage, segment: segment, mode: scoring.mode)
            }
        }
        return days.compactMap { day in
            guard let percentage = day.percentage(using: scoring) else { segment += 1; return nil }
            return PlotPoint(id: "\(scoring.mode.shortTitle)-\(day.id)", date: day.date, percentage: percentage,
                             segment: segment, mode: scoring.mode)
        }
    }

    private func selectedDay(_ day: ProgressDay, scorings: [ScoringMode: ProgressScoring]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(day.date.formatted(date: .abbreviated, time: .omitted)).font(.subheadline.weight(.semibold))
            ForEach(measuredModes, id: \.self) { mode in
                HStack(alignment: .firstTextBaseline) {
                    Text(dayDescription(day, scoring: scorings[mode]!)).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(day.percentage(using: scorings[mode]!).map { String(format: "%.0f%%", $0) } ?? "—")
                        .font(.title2.bold()).monospacedDigit()
                        .foregroundStyle(measuredModes.count > 1 ? color(mode) : .primary)
                }
            }
        }
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
    }

    private func dayDescription(_ day: ProgressDay, scoring: ProgressScoring) -> String {
        guard let result = day.result else { return "No recorded data" }
        if result.hasConflict { return "Schedule needs attention" }
        if result.scheduledCount == 0 { return "No scheduled activities" }
        let suffix = calendar.isDate(day.date, inSameDayAs: vm.today) ? " · In progress" : ""
        if scoring.mode == .priority {
            return "\(scoring.completedPoints(result)) of \(scoring.scheduledPoints(result)) points\(suffix)"
        }
        return "\(result.completedCount) of \(result.scheduledCount) completed\(suffix)"
    }
}
