import Foundation
import Combine

final class AppViewModel: ObservableObject {
    /// The app's one copy of its data. The screens and Siri both use it, so a change
    /// made through Siri shows up on screen right away.
    static let shared = AppViewModel()

    @Published var dayStartMinutes = 8 * 60
    @Published var dayEndMinutes = 18 * 60
    @Published private(set) var catalog: [ActivityRecord] = []
    @Published private(set) var eligible: [EligibleActivity] = []
    @Published private(set) var customOrder = false
    @Published private(set) var schedule: ScheduleResult?
    @Published private(set) var scheduleError: String?
    @Published private(set) var today: Date
    @Published var errorMessage: String?
    @Published private(set) var username = ""
    @Published private(set) var goals: [PersonalGoal] = []
    /// How day performance is measured (Settings).
    @Published private(set) var progressMeasure: ProgressMeasure = .task
    /// Points a required or fixed-time activity is worth in Priority Percentage (Settings, 0–10).
    @Published private(set) var requiredActivityPoints = 10
    /// 12-hour time (with AM/PM) unless the user picks 24-hour time in Settings.
    @Published private(set) var uses24HourTime = false

    private let defaults: UserDefaults
    private let now: () -> Date
    private let calendar: Calendar
    private let storageKey = "ProductiviMe.library.v1"
    private var activeStart = 8 * 60
    private var activeEnd = 18 * 60
    private var currentDay = ""
    @Published private var progressHistory: [String: DailyProgress] = [:]
    @Published private var dayPlans: [String: DayPlan] = [:]

    struct DayPlan: Codable {
        var selections: [UUID: Bool] = [:]
        var completed: Set<UUID> = []
        var overrides: [UUID: ActivityRecord] = [:]
        var start: Int?
        var end: Int?
        /// Start minute of each flexible activity the user arranged by hand. nil means
        /// the day uses the optimizer's layout.
        var placements: [UUID: Int]?
        /// Activities the user dragged out of a hand-arranged schedule. They stay on the
        /// day (in the "not scheduled" list) but aren't placed automatically.
        var setAside: Set<UUID>?
    }

    struct DaySchedule {
        let date: Date
        let start: Int
        let end: Int
        var eligible: [EligibleActivity]
        var schedule: ScheduleResult?
        var error: String?

        var completionSummary: String {
            let names = Set(schedule?.intervals.flatMap { $0.activities.map(\.name) } ?? [])
            let count = eligible.filter { names.contains($0.record.name) && $0.completed }.count
            return "\(count) of \(names.count) completed"
        }
    }
    private var canSave = true

    private struct SavedState: Codable {
        var catalog: [ActivityRecord]
        var customOrder: Bool
        var dayStart: Int
        var dayEnd: Int
        var day: String
        var selections: [UUID: Bool]
        var completed: Set<UUID>
        var dayPlans: [String: DayPlan]?
        var username: String?
        var goals: [PersonalGoal]?
        var progressHistory: [String: DailyProgress]?
        var progressMeasure: ProgressMeasure?
        var requiredActivityPoints: Int?
        var uses24HourTime: Bool?
    }

    init(defaults: UserDefaults = .standard, calendar: Calendar = .autoupdatingCurrent,
         now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.calendar = calendar
        self.now = now
        today = now()
        if let data = defaults.data(forKey: storageKey) {
            do {
                let saved = try JSONDecoder().decode(SavedState.self, from: data)
                progressHistory = saved.progressHistory ?? [:]
                username = saved.username ?? ""
                goals = saved.goals ?? []
                progressMeasure = saved.progressMeasure ?? .task
                requiredActivityPoints = min(max(saved.requiredActivityPoints ?? 10, 0), 10)
                uses24HourTime = saved.uses24HourTime ?? false
                catalog = saved.catalog
                customOrder = saved.customOrder
                dayStartMinutes = saved.dayStart
                dayEndMinutes = saved.dayEnd
                activeStart = saved.dayStart
                activeEnd = saved.dayEnd
                currentDay = saved.day
                dayPlans = saved.dayPlans ?? [:]
                if saved.dayPlans == nil, !saved.day.isEmpty {
                    dayPlans[saved.day] = DayPlan(selections: saved.selections, completed: saved.completed)
                }
                if saved.progressHistory == nil {
                    let knownDays = Set(dayPlans.keys).union([saved.day])
                    for key in knownDays {
                        if let date = date(forDayKey: key) { recordProgress(for: date) }
                    }
                }
            } catch {
                // Never overwrite a library that could not be read.
                canSave = false
                errorMessage = "Your saved activities could not be loaded. The saved library has been preserved."
            }
        }
        refreshToday()
    }

    var orderedCatalog: [ActivityRecord] {
        customOrder ? catalog : catalog.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    var activeDayRange: String { timeRange(activeStart, activeEnd) }

    /// A time of day in the user's chosen format (12- or 24-hour).
    func time(_ minutes: Int) -> String { TimeParser.display(minutes, uses24Hour: uses24HourTime) }
    /// Reformats an engine "H:MM" string in the user's chosen format.
    func time(_ engineTime: String) -> String { TimeParser.display(engineTime, uses24Hour: uses24HourTime) }
    func timeRange(_ start: Int, _ end: Int, separator: String = " – ") -> String {
        TimeParser.displayRange(start, end, uses24Hour: uses24HourTime, separator: separator)
    }
    func detailText(_ record: ActivityRecord) -> String { record.detailText(uses24Hour: uses24HourTime) }

    func setUses24HourTime(_ value: Bool) {
        uses24HourTime = value
        save()
    }

    var completionSummary: String {
        let scheduled = Set(schedule?.intervals.flatMap { $0.activities.map(\.id) } ?? [])
        let done = eligible.filter { scheduled.contains($0.record.name) && $0.completed }.count
        return "\(done) of \(scheduled.count) completed"
    }

    func refreshToday() {
        today = now()
        let day = ActivityRecord.dayKey(today, calendar: calendar)
        currentDay = day
        rebuildSchedule()
        save()
    }

    func refreshIfNeeded() {
        if currentDay != ActivityRecord.dayKey(now(), calendar: calendar) { refreshToday() }
    }

    @discardableResult
    func applyDayHours() -> Bool {
        do {
            _ = try BangForYourBuck(startTime: TimeParser.toString(dayStartMinutes),
                                   endTime: TimeParser.toString(dayEndMinutes))
            activeStart = dayStartMinutes
            activeEnd = dayEndMinutes
            refreshToday()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Creating or editing an activity always saves it, even if today's hours conflict.
    @discardableResult
    func addActivity(_ input: ActivityRecord, on date: Date? = nil) -> Bool {
        guard canSave else {
            errorMessage = "The saved library could not be loaded. Restart the app before changing activities."
            return false
        }
        refreshIfNeeded()
        var record = input
        record.name = record.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !record.name.isEmpty else { errorMessage = "Enter an activity name."; return false }
        guard !catalog.contains(where: { $0.id != record.id && $0.hasSameName(as: record.name) }) else {
            errorMessage = "An activity with this name already exists. Edit it in Activities instead."
            return false
        }
        guard record.weekdays.isSubset(of: Set(1...7)) else { return false }
        if case .flexible(let duration, let value, let required) = record.details {
            record.details = .flexible(duration: duration, value: required ? nil : value, doToday: required)
            if !required { record.window = nil }
        } else { record.window = nil }
        do { _ = try makeEngineActivity(record) }
        catch { errorMessage = error.localizedDescription; return false }
        let targetDate = date ?? today
        if record.oneTimeDay.isEmpty { record.oneTimeDay = dayKey(targetDate) }
        let previous = catalog.first { $0.id == record.id }
        // Older recurring records have no start date; editing them must not
        // unexpectedly hide their earlier occurrences.
        if !record.weekdays.isEmpty && record.recurrenceStart == nil && (previous == nil || previous!.weekdays.isEmpty) {
            record.recurrenceStart = calendar.startOfDay(for: targetDate)
        }
        if let index = catalog.firstIndex(where: { $0.id == record.id }) {
            catalog[index] = record
        } else {
            catalog.append(record)
        }
        rebuildSchedule()
        save()
        return true
    }

    func deleteActivity(id: UUID) {
        refreshIfNeeded()
        catalog.removeAll { $0.id == id }
        for day in Array(dayPlans.keys) {
            dayPlans[day]?.selections.removeValue(forKey: id)
            dayPlans[day]?.completed.remove(id)
            dayPlans[day]?.overrides.removeValue(forKey: id)
        }
        rebuildSchedule()
        save()
    }

    func moveActivities(from offsets: IndexSet, to destination: Int) {
        var ordered = orderedCatalog
        let moved = offsets.sorted().map { ordered[$0] }
        for index in offsets.sorted(by: >) { ordered.remove(at: index) }
        ordered.insert(contentsOf: moved, at: destination - offsets.filter { $0 < destination }.count)
        catalog = ordered
        customOrder = true
        save()
    }

    func useAlphabeticalOrder() { customOrder = false; save() }

    func dayKey(_ date: Date) -> String { ActivityRecord.dayKey(date, calendar: calendar) }

    func toggleSelection(of record: ActivityRecord, on date: Date? = nil) {
        refreshIfNeeded()
        let date = date ?? today
        guard let saved = catalog.first(where: { $0.id == record.id }) else { return }
        let selected = isSelected(saved, on: date)
        dayPlans[dayKey(date), default: DayPlan()].selections[saved.id] = !selected
        rebuildSchedule()
        recordProgress(for: date)
        save()
    }

    func isSelected(_ record: ActivityRecord, on date: Date? = nil) -> Bool {
        let date = date ?? today
        return dayPlans[dayKey(date)]?.selections[record.id] ?? record.occurs(on: date, calendar: calendar)
    }

    func hasActivities(on date: Date) -> Bool {
        catalog.contains { isSelected($0, on: date) }
    }

    func markComplete(name: String, on date: Date? = nil) {
        refreshIfNeeded()
        let date = date ?? today
        let snapshot = schedule(for: date)
        guard let entry = snapshot.eligible.first(where: { $0.record.name == name }),
              snapshot.schedule?.intervals.contains(where: { $0.activities.contains(where: { $0.name == name }) }) == true
        else { return }
        let key = dayKey(date)
        if dayPlans[key]?.completed.contains(entry.id) == true {
            dayPlans[key]?.completed.remove(entry.id)
        } else {
            dayPlans[key, default: DayPlan()].completed.insert(entry.id)
        }
        if let history = progressHistory[key], history.scheduledIDs.contains(entry.id), calendar.startOfDay(for: date) < calendar.startOfDay(for: now()) {
            var finished = history.completedIDs
            if dayPlans[key]?.completed.contains(entry.id) == true { finished.insert(entry.id) }
            else { finished.remove(entry.id) }
            progressHistory[key] = DailyProgress(id: key, date: history.date, scheduledIDs: history.scheduledIDs,
                                                 completedIDs: finished, hasConflict: history.hasConflict,
                                                 priorities: history.priorities)
        } else { recordProgress(for: date) }
        rebuildSchedule()
        save()
    }

    func isCompleted(name: String) -> Bool {
        eligible.contains { $0.record.name == name && $0.completed }
    }

    /// A date-scoped edit preserves the library record and all other occurrences.
    @discardableResult
    func updateOccurrence(_ input: ActivityRecord, on date: Date) -> Bool {
        refreshIfNeeded()
        guard canSave, catalog.contains(where: { $0.id == input.id }) else { return false }
        var record = input
        record.name = record.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !record.name.isEmpty else { errorMessage = "Enter an activity name."; return false }
        let snapshot = schedule(for: date)
        guard !snapshot.eligible.contains(where: { $0.id != record.id && $0.record.hasSameName(as: record.name) }) else {
            errorMessage = "Another activity on this day already has this name."
            return false
        }
        if case .flexible(let duration, let value, let required) = record.details {
            record.details = .flexible(duration: duration, value: required ? nil : value, doToday: required)
            if !required { record.window = nil }
        } else { record.window = nil }
        do { _ = try makeEngineActivity(record) }
        catch { errorMessage = error.localizedDescription; return false }
        let key = dayKey(date)
        dayPlans[key, default: DayPlan()].overrides[record.id] = record
        dayPlans[key, default: DayPlan()].selections[record.id] = true
        rebuildSchedule()
        recordProgress(for: date)
        save()
        return true
    }

    func hasOverride(id: UUID, on date: Date) -> Bool { dayPlans[dayKey(date)]?.overrides[id] != nil }

    func resetOccurrence(id: UUID, on date: Date) {
        refreshIfNeeded()
        dayPlans[dayKey(date)]?.overrides.removeValue(forKey: id)
        rebuildSchedule()
        recordProgress(for: date)
        save()
    }

    @discardableResult
    func setDayHours(start: Int, end: Int, on date: Date) -> Bool {
        refreshIfNeeded()
        do {
            _ = try BangForYourBuck(startTime: TimeParser.toString(start), endTime: TimeParser.toString(end))
            dayPlans[dayKey(date), default: DayPlan()].start = start
            dayPlans[dayKey(date), default: DayPlan()].end = end
            rebuildSchedule()
            recordProgress(for: date)
            save()
            return true
        } catch { errorMessage = error.localizedDescription; return false }
    }

    func useDefaultHours(on date: Date) {
        refreshIfNeeded()
        dayPlans[dayKey(date)]?.start = nil
        dayPlans[dayKey(date)]?.end = nil
        rebuildSchedule()
        recordProgress(for: date)
        save()
    }

    /// The day's hours: its own if set, otherwise the default Day Hours.
    func dayHours(on date: Date) -> TimeWindow {
        let plan = dayPlans[dayKey(date)]
        return TimeWindow(start: plan?.start ?? activeStart, end: plan?.end ?? activeEnd)
    }

    /// Pure projection: browsing the calendar never changes today's state or saves previews.
    func schedule(for date: Date) -> DaySchedule {
        let plan = dayPlans[dayKey(date)] ?? DayPlan()
        return buildSchedule(for: date, start: plan.start ?? activeStart, end: plan.end ?? activeEnd,
                             including: { self.isSelected($0, on: date) }, usePlacements: true)
    }

    /// What the scheduler would produce for `date` with different hours and activities.
    /// Nothing is saved; use `applySchedulePlan` to make it the day's schedule.
    func previewSchedule(for date: Date, start: Int, end: Int, activityIDs: Set<UUID>) -> DaySchedule {
        buildSchedule(for: date, start: start, end: end, including: { activityIDs.contains($0.id) })
    }

    /// Makes `start`–`end` and exactly `activityIDs` this date's plan. Completions and
    /// per-day edits are kept. Returns false (and sets `errorMessage`) for invalid hours.
    @discardableResult
    func applySchedulePlan(on date: Date, start: Int, end: Int, activityIDs: Set<UUID>) -> Bool {
        refreshIfNeeded()
        do {
            _ = try BangForYourBuck(startTime: TimeParser.toString(start), endTime: TimeParser.toString(end))
        } catch { errorMessage = error.localizedDescription; return false }
        let key = dayKey(date)
        dayPlans[key, default: DayPlan()].start = start
        dayPlans[key, default: DayPlan()].end = end
        dayPlans[key, default: DayPlan()].placements = nil // back to the optimal layout
        dayPlans[key, default: DayPlan()].setAside = nil
        for record in catalog {
            dayPlans[key, default: DayPlan()].selections[record.id] = activityIDs.contains(record.id)
        }
        rebuildSchedule()
        recordProgress(for: date)
        save()
        return true
    }

    /// False when the optimizer, using the same hours and activities, would fit more
    /// required activities or reach a higher priority total than the day's current
    /// layout (for example after activities were moved by hand), or when the day's
    /// schedule can't be built.
    func isScheduleOptimal(on date: Date) -> Bool {
        let current = schedule(for: date)
        guard let now = current.schedule else { return false }
        let best = previewSchedule(for: date, start: current.start, end: current.end,
                                   activityIDs: Set(current.eligible.map(\.id)))
        guard let bestResult = best.schedule else { return true }
        func requiredCount(_ result: ScheduleResult) -> Int {
            result.intervals.flatMap(\.activities).filter { !$0.isFixed && $0.value == nil }.count
        }
        if requiredCount(bestResult) > requiredCount(now) { return false }
        return bestResult.totalValue <= now.totalValue
    }

    /// Whether the day uses a hand-made arrangement instead of the optimizer's layout.
    func hasManualLayout(on date: Date) -> Bool { dayPlans[dayKey(date)]?.placements != nil }

    /// Moves a flexible activity to start at `minute`. Everything
    /// else stays where it is. Returns false if it would overlap or leave the day's hours.
    @discardableResult
    func moveActivity(id: UUID, toStart minute: Int, on date: Date) -> Bool {
        guard flexibleDuration(of: id, in: schedule(for: date)) != nil else { return false }
        var positions = currentPlacements(on: date)
        var aside = dayPlans[dayKey(date)]?.setAside ?? []
        positions[id] = minute
        aside.remove(id)
        return savePlacements(positions, setAside: aside, on: date)
    }

    /// Whether a flexible activity currently has a place in the day's schedule.
    func isScheduled(id: UUID, on date: Date) -> Bool { currentPlacements(on: date)[id] != nil }

    /// Takes a flexible activity out of the schedule into the "not scheduled" list.
    @discardableResult
    func setAsideActivity(id: UUID, on date: Date) -> Bool {
        guard flexibleDuration(of: id, in: schedule(for: date)) != nil else { return false }
        var positions = currentPlacements(on: date)
        var aside = dayPlans[dayKey(date)]?.setAside ?? []
        positions[id] = nil
        aside.insert(id)
        return savePlacements(positions, setAside: aside, on: date)
    }

    /// Puts an unscheduled activity where a scheduled one starts, sending that one to
    /// the "not scheduled" list. Returns false if the newcomer wouldn't fit there.
    @discardableResult
    func replaceActivity(_ scheduled: UUID, with incoming: UUID, on date: Date) -> Bool {
        var positions = currentPlacements(on: date)
        guard let start = positions[scheduled], positions[incoming] == nil,
              flexibleDuration(of: incoming, in: schedule(for: date)) != nil else { return false }
        var aside = dayPlans[dayKey(date)]?.setAside ?? []
        positions[scheduled] = nil
        positions[incoming] = start
        aside.insert(scheduled)
        aside.remove(incoming)
        return savePlacements(positions, setAside: aside, on: date)
    }

    /// Swaps two flexible activities: the later one moves to where the earlier one
    /// started, and the earlier one ends where the later one ended, keeping the gap
    /// between them. Returns false if that would overlap something else.
    @discardableResult
    func swapActivities(_ first: UUID, _ second: UUID, on date: Date) -> Bool {
        guard first != second else { return false }
        var positions = currentPlacements(on: date)
        let day = schedule(for: date)
        guard let startA = positions[first], let startB = positions[second],
              let durA = flexibleDuration(of: first, in: day), let durB = flexibleDuration(of: second, in: day)
        else { return false }
        let (earlier, later) = startA <= startB ? ((first, startA, durA), (second, startB, durB))
                                                : ((second, startB, durB), (first, startA, durA))
        let gap = later.1 - (earlier.1 + earlier.2)
        positions[later.0] = earlier.1
        positions[earlier.0] = earlier.1 + later.2 + gap
        return savePlacements(positions, setAside: dayPlans[dayKey(date)]?.setAside ?? [], on: date)
    }

    /// Returns the day to the optimizer's layout.
    func resetToOptimalLayout(on date: Date) {
        dayPlans[dayKey(date)]?.placements = nil
        dayPlans[dayKey(date)]?.setAside = nil
        rebuildSchedule()
        recordProgress(for: date)
        save()
    }

    /// Where a flexible activity may go on a day: its "Can be done between" range
    /// (required activities only) within the day's hours.
    private func allowedRange(of record: ActivityRecord, start: Int, end: Int) -> (start: Int, end: Int) {
        guard case .flexible(_, _, true) = record.details, let window = record.window else { return (start, end) }
        return (max(start, window.start), min(end, window.end))
    }

    private func flexibleDuration(of id: UUID, in day: DaySchedule) -> Int? {
        guard let record = day.eligible.first(where: { $0.id == id })?.record,
              case .flexible(let duration, _, _) = record.details else { return nil }
        return duration
    }

    /// Where every scheduled flexible activity starts right now.
    private func currentPlacements(on date: Date) -> [UUID: Int] {
        let day = schedule(for: date)
        var result: [UUID: Int] = [:]
        for interval in day.schedule?.intervals ?? [] {
            for activity in interval.activities where !activity.isFixed {
                if let entry = day.eligible.first(where: { $0.record.name == activity.name }),
                   let start = try? TimeParser.parse(interval.start) {
                    result[entry.id] = start
                }
            }
        }
        return result
    }

    /// Saves positions if none overlap each other, fixed activities, or the day's edges.
    private func savePlacements(_ positions: [UUID: Int], setAside: Set<UUID>, on date: Date) -> Bool {
        let day = schedule(for: date)
        var blocks: [(Int, Int)] = []
        for entry in day.eligible {
            switch entry.record.details {
            case .set(let s, let e): blocks.append((s, e))
            case .flexible(let duration, _, _):
                if let start = positions[entry.id] {
                    let allowed = allowedRange(of: entry.record, start: day.start, end: day.end)
                    guard start >= allowed.start, start + duration <= allowed.end else { return false }
                    blocks.append((start, start + duration))
                }
            }
        }
        blocks.sort { $0.0 < $1.0 }
        guard blocks.allSatisfy({ $0.0 >= day.start && $0.1 <= day.end }) else { return false }
        for index in blocks.indices.dropFirst() where blocks[index].0 < blocks[index - 1].1 { return false }
        refreshIfNeeded()
        dayPlans[dayKey(date), default: DayPlan()].placements = positions
        dayPlans[dayKey(date), default: DayPlan()].setAside = setAside
        rebuildSchedule()
        recordProgress(for: date)
        save()
        return true
    }

    /// Builds a schedule that keeps hand-placed activities where they are. Activities
    /// without a valid position go into the earliest gap that fits (required first,
    /// then higher priority); anything that can't fit is left out.
    private func manualSchedule(_ eligible: [EligibleActivity], start: Int, end: Int,
                                placements: [UUID: Int], setAside: Set<UUID>) -> ScheduleResult {
        var taken: [(Int, Int)] = []
        var intervals: [ScheduleResult.ScheduledInterval] = []
        var totalValue = 0
        func overlaps(_ s: Int, _ e: Int) -> Bool { taken.contains { s < $0.1 && e > $0.0 } }
        func add(_ name: String, _ s: Int, _ e: Int, value: Int?, fixed: Bool) {
            taken.append((s, e))
            intervals.append(.init(start: TimeParser.toString(s), end: TimeParser.toString(e), durationMinutes: e - s,
                                   activities: [.init(name: name, durationMinutes: e - s, value: value, isFixed: fixed)]))
            if !fixed { totalValue += value ?? 0 }
        }
        for entry in eligible {
            if case .set(let s, let e) = entry.record.details { add(entry.record.name, s, e, value: nil, fixed: true) }
        }
        typealias Flex = (entry: EligibleActivity, duration: Int, value: Int?, allowed: (start: Int, end: Int))
        let flexible: [Flex] = eligible.compactMap { entry in
            guard case .flexible(let duration, let value, let required) = entry.record.details else { return nil }
            return (entry, duration, required ? nil : (value ?? 5), allowedRange(of: entry.record, start: start, end: end))
        }
        var unplaced: [Flex] = []
        for item in flexible.sorted(by: { (placements[$0.entry.id] ?? .max) < (placements[$1.entry.id] ?? .max) }) {
            if let s = placements[item.entry.id], s >= item.allowed.start, s + item.duration <= item.allowed.end,
               !overlaps(s, s + item.duration) {
                add(item.entry.record.name, s, s + item.duration, value: item.value, fixed: false)
            } else if !setAside.contains(item.entry.id) {
                unplaced.append(item)
            }
        }
        unplaced.sort {
            if ($0.value == nil) != ($1.value == nil) { return $0.value == nil }
            // Required activities with the narrowest "Can be done between" range go first.
            let roomA = $0.allowed.end - $0.allowed.start, roomB = $1.allowed.end - $1.allowed.start
            if $0.value == nil && roomA != roomB { return roomA < roomB }
            if ($0.value ?? 0) != ($1.value ?? 0) { return ($0.value ?? 0) > ($1.value ?? 0) }
            return $0.entry.record.name < $1.entry.record.name
        }
        for item in unplaced {
            var cursor = item.allowed.start
            while cursor + item.duration <= item.allowed.end {
                if let blocker = taken.filter({ cursor < $0.1 && cursor + item.duration > $0.0 }).map(\.1).max() {
                    cursor = blocker
                } else {
                    add(item.entry.record.name, cursor, cursor + item.duration, value: item.value, fixed: false)
                    break
                }
            }
        }
        // Free time between activities.
        var cursor = start
        for block in taken.sorted(by: { $0.0 < $1.0 }) {
            if block.0 > cursor {
                intervals.append(.init(start: TimeParser.toString(cursor), end: TimeParser.toString(block.0),
                                       durationMinutes: block.0 - cursor, activities: []))
            }
            cursor = max(cursor, block.1)
        }
        if cursor < end {
            intervals.append(.init(start: TimeParser.toString(cursor), end: TimeParser.toString(end),
                                   durationMinutes: end - cursor, activities: []))
        }
        intervals.sort { ((try? TimeParser.parse($0.start)) ?? 0) < ((try? TimeParser.parse($1.start)) ?? 0) }
        return ScheduleResult(intervals: intervals, totalValue: totalValue)
    }

    private func buildSchedule(for date: Date, start: Int, end: Int,
                               including isIncluded: (ActivityRecord) -> Bool,
                               usePlacements: Bool = false) -> DaySchedule {
        let plan = dayPlans[dayKey(date)] ?? DayPlan()
        let entries = catalog.filter(isIncluded)
            .sorted { $0.id.uuidString < $1.id.uuidString }.map {
                EligibleActivity(record: plan.overrides[$0.id] ?? $0, completed: plan.completed.contains($0.id))
            }
        var result = DaySchedule(date: date, start: start, end: end, eligible: entries)
        do {
            let engine = try BangForYourBuck(startTime: TimeParser.toString(start), endTime: TimeParser.toString(end))
            for index in result.eligible.indices {
                do { try engine.addActivity(makeEngineActivity(result.eligible[index].record)) }
                catch { result.eligible[index].conflict = error.localizedDescription }
            }
            guard !result.eligible.contains(where: { $0.conflict != nil }) else {
                result.error = "Resolve the activities below or change this day's hours to generate its schedule."
                return result
            }
            if usePlacements, let placements = plan.placements {
                result.schedule = manualSchedule(result.eligible, start: start, end: end, placements: placements,
                                                 setAside: plan.setAside ?? [])
            } else {
                result.schedule = try engine.generateSchedule()
            }
        } catch { result.error = error.localizedDescription }
        return result
    }

    /// Empty/missing days stay distinct from genuine zero-percent days.
    func progressDays(count: Int) -> [ProgressDay] {
        guard count > 0 else { return [] }
        let end = calendar.startOfDay(for: now())
        return (0..<count).reversed().compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: end) else { return nil }
            let key = dayKey(date)
            return ProgressDay(id: key, date: date, result: progressHistory[key])
        }
    }

    /// Direct lookup is not limited to the graph's 7/30/90-day window.
    func progress(on date: Date) -> ProgressDay {
        let date = calendar.startOfDay(for: date)
        let key = dayKey(date)
        let result = date <= calendar.startOfDay(for: now()) ? progressHistory[key] : nil
        return ProgressDay(id: key, date: date, result: result)
    }

    private func recordProgress(for date: Date) {
        // Today's snapshot is recorded by rebuildSchedule; future plans aren't results.
        guard calendar.startOfDay(for: date) < calendar.startOfDay(for: now()) else { return }
        recordProgress(schedule(for: date))
    }

    private func recordProgress(_ day: DaySchedule) {
        guard calendar.startOfDay(for: day.date) <= calendar.startOfDay(for: now()) else { return }
        let names = Set(day.schedule?.intervals.flatMap { $0.activities.map(\.name) } ?? [])
        let scheduled = day.eligible.filter { names.contains($0.record.name) }
        let key = dayKey(day.date)
        progressHistory[key] = DailyProgress(id: key, date: calendar.startOfDay(for: day.date),
            scheduledIDs: Set(scheduled.map(\.id)), completedIDs: Set(scheduled.filter(\.completed).map(\.id)),
            hasConflict: day.error != nil,
            priorities: Self.priorities(of: scheduled.map(\.record)))
    }

    private func date(forDayKey key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 4 else { return nil }
        return calendar.date(from: DateComponents(era: parts[0], year: parts[1], month: parts[2], day: parts[3]))
    }

    @discardableResult
    func saveGoal(_ goal: PersonalGoal) -> Bool {
        guard canSave else { return false }
        var goal = goal
        goal.title = goal.title.trimmingCharacters(in: .whitespacesAndNewlines)
        goal.notes = goal.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        goal.incentive = goal.incentive.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !goal.title.isEmpty else { return false }
        if let target = goal.target, target.endExclusive(calendar: calendar) == nil { return false }
        if let index = goals.firstIndex(where: { $0.id == goal.id }) {
            goals[index] = goal
        } else {
            goals.append(goal)
        }
        save()
        return true
    }

    func goalProgress(for goal: PersonalGoal) -> GoalProgress? {
        guard let target = goal.target else { return nil }
        let scoring = scoring(progressMeasure.primaryScoring)
        return GoalProgress(target: target, history: Array(progressHistory.values), now: now(), calendar: calendar,
                            remainingOccurrences: projectedGoalOccurrences(target, scoring: scoring), scoring: scoring)
    }

    func goalActivityNames(_ target: ProductivityTarget) -> [String] {
        guard let ids = target.activityIDs else { return ["All activities"] }
        return ids.map { id in
            catalog.first { $0.id == id }?.name ?? "\(target.activityNames?[id] ?? "Deleted activity") (deleted)"
        }.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// Planned points still to come in a goal's period (occurrences, in task mode).
    private func projectedGoalOccurrences(_ target: ProductivityTarget, scoring: ProgressScoring) -> Int {
        guard let end = target.endExclusive(calendar: calendar) else { return 0 }
        let today = calendar.startOfDay(for: now())
        let start = max(calendar.startOfDay(for: target.startDate), today)
        guard start < end else { return 0 }
        let activities = catalog.filter { target.activityIDs?.contains($0.id) ?? true }
        // Today uses the actual generated schedule. Future counts are planned
        // occurrences, not optimizer promises; edits automatically update the estimate.
        var count = 0
        var futureStart = start
        if start == today {
            let record = progressHistory[dayKey(today)]
            if let record, !record.hasConflict {
                let ids = target.activityIDs.map { record.scheduledIDs.intersection($0) } ?? record.scheduledIDs
                count = ids.reduce(0) { $0 + scoring.points(for: $1, in: record) }
            }
            futureStart = calendar.date(byAdding: .day, value: 1, to: today)!
        }
        guard futureStart < end else { return count }
        for activity in activities {
            let points = activityPoints(activity, scoring: scoring)
            if activity.weekdays.isEmpty {
                if let date = date(forDayKey: activity.oneTimeDay), date >= futureStart && date < end { count += points }
            } else {
                let lower = max(futureStart, activity.recurrenceStart.map { calendar.startOfDay(for: $0) } ?? futureStart)
                if lower < end {
                    let days = calendar.dateComponents([.day], from: lower, to: end).day!
                    count += (days / 7) * activity.weekdays.count * points
                    let weekday = calendar.component(.weekday, from: lower)
                    for offset in 0..<(days % 7) {
                        if activity.weekdays.contains((weekday - 1 + offset) % 7 + 1) { count += points }
                    }
                }
            }
        }
        // Apply explicit include/skip decisions without iterating every future day.
        for (key, plan) in dayPlans {
            guard let date = date(forDayKey: key), date >= futureStart && date < end else { continue }
            for activity in activities {
                if let selected = plan.selections[activity.id] {
                    let points = activityPoints(plan.overrides[activity.id] ?? activity, scoring: scoring)
                    count += ((selected ? 1 : 0) - (activity.occurs(on: date, calendar: calendar) ? 1 : 0)) * points
                }
            }
        }
        return max(0, count)
    }

    // MARK: - Progress measure

    /// Priority of each flexible, non-required activity. Required and fixed-time
    /// activities are left out; they're worth `requiredActivityPoints`.
    private static func priorities(of records: [ActivityRecord]) -> [UUID: Int] {
        var result: [UUID: Int] = [:]
        for record in records {
            if case .flexible(_, let value, let required) = record.details, !required {
                result[record.id] = value ?? 5
            }
        }
        return result
    }

    private func activityPoints(_ activity: ActivityRecord, scoring: ProgressScoring) -> Int {
        guard scoring.mode == .priority else { return 1 }
        return Self.priorities(of: [activity])[activity.id] ?? scoring.requiredPoints
    }

    /// Scoring for one measure, using the current Settings.
    func scoring(_ mode: ScoringMode) -> ProgressScoring {
        ProgressScoring(mode: mode, requiredPoints: requiredActivityPoints,
                        fallbackPriorities: Self.priorities(of: catalog))
    }

    func setProgressMeasure(_ measure: ProgressMeasure) {
        guard canSave else { return }
        progressMeasure = measure
        save()
    }

    func setRequiredActivityPoints(_ points: Int) {
        guard canSave else { return }
        requiredActivityPoints = min(max(points, 0), 10)
        save()
    }

    func toggleGoalCompletion(id: UUID) {
        guard canSave, let index = goals.firstIndex(where: { $0.id == id }) else { return }
        goals[index].isCompleted.toggle()
        save()
    }

    func deleteGoal(id: UUID) {
        guard canSave else { return }
        goals.removeAll { $0.id == id }
        save()
    }

    func setUsername(_ name: String) {
        username = name.trimmingCharacters(in: .whitespacesAndNewlines)
        save()
    }

    enum CurrentScheduleStatus: Equatable {
        case activity(name: String, start: String, end: String, completed: Bool)
        case freeTime(until: String)
        case beforeDay(starts: String)
        case dayEnded
        case conflict(String)
    }

    /// Uses the cached schedule during the day, so the live clock never reruns
    /// the optimizer every second. A new date is projected until the day refresh fires.
    func currentScheduleStatus(at date: Date) -> CurrentScheduleStatus {
        let day: DaySchedule
        if dayKey(date) == currentDay {
            let plan = dayPlans[currentDay]
            day = DaySchedule(date: date, start: plan?.start ?? activeStart,
                              end: plan?.end ?? activeEnd, eligible: eligible,
                              schedule: schedule, error: scheduleError)
        } else { day = schedule(for: date) }
        let components = calendar.dateComponents([.hour, .minute], from: date)
        let minute = (components.hour ?? 0) * 60 + (components.minute ?? 0)
        if minute < day.start { return .beforeDay(starts: TimeParser.toString(day.start)) }
        if minute >= day.end { return .dayEnded }
        if let error = day.error { return .conflict(error) }
        guard let interval = day.schedule?.intervals.first(where: {
            guard let start = try? TimeParser.parse($0.start), let end = try? TimeParser.parse($0.end) else { return false }
            return minute >= start && minute < end
        }) else { return .freeTime(until: TimeParser.toString(day.end)) }
        guard let activity = interval.activities.first else { return .freeTime(until: interval.end) }
        return .activity(name: activity.name, start: interval.start, end: interval.end,
                         completed: day.eligible.first { $0.record.name == activity.name }?.completed ?? false)
    }

    private func rebuildSchedule() {
        let snapshot = schedule(for: today)
        eligible = snapshot.eligible
        schedule = snapshot.schedule
        scheduleError = snapshot.error
        recordProgress(snapshot)
    }

    private func makeEngineActivity(_ record: ActivityRecord) throws -> Activity {
        switch record.details {
        case .set(let start, let end):
            return try SetActivity(name: record.name, startTime: TimeParser.toString(start),
                                   endTime: TimeParser.toString(end))
        case .flexible(let duration, let value, let required):
            return try FlexibleActivity(name: record.name, durationStr: TimeParser.toString(duration),
                                        value: value, mustDo: required, window: record.window)
        }
    }

    private func save() {
        guard canSave else { return }
        do {
            let data = try JSONEncoder().encode(SavedState(catalog: catalog, customOrder: customOrder,
                dayStart: activeStart, dayEnd: activeEnd, day: currentDay,
                selections: dayPlans[currentDay]?.selections ?? [:],
                completed: dayPlans[currentDay]?.completed ?? [], dayPlans: dayPlans, username: username, goals: goals, progressHistory: progressHistory,
                progressMeasure: progressMeasure, requiredActivityPoints: requiredActivityPoints,
                uses24HourTime: uses24HourTime))
            defaults.set(data, forKey: storageKey)
        } catch { errorMessage = "Your changes could not be saved: \(error.localizedDescription)" }
    }
}
