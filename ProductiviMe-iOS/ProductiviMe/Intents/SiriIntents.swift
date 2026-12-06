import AppIntents
import Foundation

// Siri commands. Each one calls the same AppViewModel functions the screens use,
// so every rule the app enforces (unique names, day hours, required activities
// fitting) applies here too.

// MARK: - Phrases

nonisolated struct ProductiviMeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddActivityIntent(),
            phrases: [
                "Add an activity in \(.applicationName)",
                "Add a new activity in \(.applicationName)",
                "Create an activity in \(.applicationName)",
                "Create a new activity in \(.applicationName)",
            ],
            shortTitle: "Add Activity",
            systemImageName: "plus.circle")
        AppShortcut(
            intent: AddToDayIntent(),
            phrases: [
                "Add \(\.$activity) to today in \(.applicationName)",
                "Add \(\.$activity) to my day in \(.applicationName)",
                "Schedule \(\.$activity) today in \(.applicationName)",
                "Add a saved activity to today in \(.applicationName)",
            ],
            shortTitle: "Add to Today",
            systemImageName: "calendar.badge.plus")
        AppShortcut(
            intent: MarkDoneIntent(),
            phrases: [
                "Mark \(\.$activity) done in \(.applicationName)",
                "Mark \(\.$activity) as done in \(.applicationName)",
                "I finished \(\.$activity) in \(.applicationName)",
                "Complete an activity in \(.applicationName)",
            ],
            shortTitle: "Mark Done",
            systemImageName: "checkmark.circle")
        AppShortcut(
            intent: WhatsNextIntent(),
            phrases: [
                "What's next in \(.applicationName)",
                "What's on my schedule in \(.applicationName)",
                "What should I do now in \(.applicationName)",
            ],
            shortTitle: "What's Next",
            systemImageName: "clock")
        AppShortcut(
            intent: OptimizeScheduleIntent(),
            phrases: [
                "Optimize my schedule in \(.applicationName)",
                "Optimize today in \(.applicationName)",
            ],
            shortTitle: "Optimize Schedule",
            systemImageName: "wand.and.stars")
    }
}

// MARK: - Saved activities Siri can name

nonisolated struct ActivityEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Activity"
    static let defaultQuery = ActivityQuery()

    let id: UUID
    let name: String
    let detail: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(detail)")
    }
}

nonisolated struct ActivityQuery: EntityStringQuery {
    func entities(for identifiers: [UUID]) async throws -> [ActivityEntity] {
        await MainActor.run { SiriSupport.activities().filter { identifiers.contains($0.id) } }
    }

    func entities(matching string: String) async throws -> [ActivityEntity] {
        await MainActor.run {
            SiriSupport.activities().filter { $0.name.localizedCaseInsensitiveContains(string) }
        }
    }

    func suggestedEntities() async throws -> [ActivityEntity] {
        await MainActor.run { SiriSupport.activities() }
    }
}

// MARK: - Add a new activity

struct AddActivityIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Activity"
    static let description = IntentDescription(
        "Creates a flexible activity and adds it to a day's schedule (today unless you pick a date).")

    @Parameter(title: "Name", requestValueDialog: "What's the activity called?")
    var name: String

    @Parameter(title: "Duration", defaultUnit: .minutes, requestValueDialog: "How long will it take?")
    var duration: Measurement<UnitDuration>

    @Parameter(title: "Must do", description: "Required activities are always scheduled and have no priority.",
               default: false)
    var mustDo: Bool

    @Parameter(title: "Priority", description: "1 = low, 10 = high", inclusiveRange: (1, 10))
    var priority: Int?

    @Parameter(title: "Date", kind: .date)
    var date: Date?

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$name) for \(\.$duration)") {
            \.$mustDo
            \.$priority
            \.$date
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let vm = AppViewModel.shared
        vm.refreshIfNeeded()
        let minutes = Int(duration.converted(to: .minutes).value.rounded())
        guard minutes > 0 else { throw SiriMessage("The activity needs to be at least one minute long.") }
        if !mustDo && priority == nil {
            throw $priority.needsValueError("What priority, from 1 to 10?")
        }
        let day = date ?? vm.today
        let record = ActivityRecord(
            name: name, details: .flexible(duration: minutes, value: mustDo ? nil : priority, doToday: mustDo))
        guard vm.addActivity(record, on: day) else { throw SiriSupport.lastError(or: "I couldn't add that activity.") }

        let detail = mustDo ? "required" : "priority \(priority ?? 5)"
        var reply = "Added \(record.name) to \(SiriSupport.dayName(day)): \(SiriSupport.spoken(minutes: minutes)), \(detail)."
        if !SiriSupport.isScheduled(name: record.name, on: day) {
            reply += " It doesn't fit in the schedule right now, so it's waiting in the not-scheduled list."
        }
        return .result(dialog: "\(reply)")
    }
}

// MARK: - Add a saved activity to today

struct AddToDayIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Saved Activity to a Day"
    static let description = IntentDescription("Adds one of your saved activities to a day's schedule.")

    @Parameter(title: "Activity", requestValueDialog: "Which activity?")
    var activity: ActivityEntity

    @Parameter(title: "Date", kind: .date)
    var date: Date?

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$activity) to \(\.$date)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let vm = AppViewModel.shared
        vm.refreshIfNeeded()
        let day = date ?? vm.today
        guard let record = vm.catalog.first(where: { $0.id == activity.id }) else {
            throw SiriMessage("I couldn't find \(activity.name). It may have been deleted.")
        }
        let dayName = SiriSupport.dayName(day)
        if vm.isSelected(record, on: day) {
            return .result(dialog: "\(record.name) is already on \(dayName)'s schedule.")
        }
        vm.toggleSelection(of: record, on: day)
        if let error = vm.schedule(for: day).error {
            return .result(dialog: "Added \(record.name) to \(dayName), but the schedule needs attention: \(error)")
        }
        guard SiriSupport.isScheduled(name: record.name, on: day) else {
            return .result(dialog: "Added \(record.name) to \(dayName), but it doesn't fit in the schedule right now.")
        }
        return .result(dialog: "Added \(record.name) to \(dayName).")
    }
}

// MARK: - Mark an activity done

struct MarkDoneIntent: AppIntent {
    static let title: LocalizedStringResource = "Mark Activity Done"
    static let description = IntentDescription("Marks one of today's scheduled activities as completed.")

    @Parameter(title: "Activity", requestValueDialog: "Which activity did you finish?")
    var activity: ActivityEntity

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let vm = AppViewModel.shared
        vm.refreshIfNeeded()
        let today = vm.today
        let snapshot = vm.schedule(for: today)
        guard let entry = snapshot.eligible.first(where: { $0.id == activity.id }),
              SiriSupport.isScheduled(name: entry.record.name, on: today) else {
            throw SiriMessage("\(activity.name) isn't on today's schedule.")
        }
        if entry.completed { return .result(dialog: "\(entry.record.name) is already marked done.") }
        vm.markComplete(name: entry.record.name, on: today)
        return .result(dialog: "Nice work! \(entry.record.name) is marked done.")
    }
}

// MARK: - What's next

struct WhatsNextIntent: AppIntent {
    static let title: LocalizedStringResource = "What's Next"
    static let description = IntentDescription("Tells you what's on your schedule right now and what comes next.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let vm = AppViewModel.shared
        vm.refreshIfNeeded()
        let now = Date()
        let reply: String
        switch vm.currentScheduleStatus(at: now) {
        case .activity(let name, _, let end, let completed):
            var text = completed ? "You've finished \(name), which runs until \(vm.time(end))."
                                 : "Right now it's \(name), until \(vm.time(end))."
            if let next = SiriSupport.nextActivity(after: end) { text += " Then \(next.name) at \(vm.time(next.start))." }
            reply = text
        case .freeTime(let until):
            if let next = SiriSupport.nextActivity(after: until, startingAt: until) {
                reply = "You're free until \(vm.time(until)). Then it's \(next.name)."
            } else {
                reply = "You're free until \(vm.time(until))."
            }
        case .beforeDay(let starts):
            if let first = SiriSupport.nextActivity(after: starts, startingAt: starts) {
                reply = "Your day starts at \(vm.time(starts)) with \(first.name)."
            } else {
                reply = "Your day starts at \(vm.time(starts))."
            }
        case .dayEnded:
            reply = "Your scheduled day is over."
        case .conflict(let message):
            reply = "Today's schedule needs attention. \(message)"
        }
        return .result(dialog: "\(reply)")
    }
}

// MARK: - Optimize today's schedule

struct OptimizeScheduleIntent: AppIntent {
    static let title: LocalizedStringResource = "Optimize Today's Schedule"
    static let description = IntentDescription(
        "Rebuilds today's schedule to fit the most required activities and the highest priority total.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let vm = AppViewModel.shared
        vm.refreshIfNeeded()
        let today = vm.today
        let day = vm.schedule(for: today)
        if let error = day.error { throw SiriMessage("Today's schedule needs attention first. \(error)") }
        if vm.isScheduleOptimal(on: today) { return .result(dialog: "Today's schedule is already optimal.") }
        guard vm.applySchedulePlan(on: today, start: day.start, end: day.end,
                                   activityIDs: Set(day.eligible.map(\.id))) else {
            throw SiriSupport.lastError(or: "I couldn't optimize today's schedule.")
        }
        return .result(dialog: "Done. Today's schedule is optimized.")
    }
}

// MARK: - Shared helpers

/// A sentence Siri says when a command can't be done.
nonisolated struct SiriMessage: Error, CustomLocalizedStringResourceConvertible {
    let text: String
    init(_ text: String) { self.text = text }
    var localizedStringResource: LocalizedStringResource { LocalizedStringResource(stringLiteral: text) }
}

@MainActor
enum SiriSupport {
    static func activities() -> [ActivityEntity] {
        let vm = AppViewModel.shared
        return vm.orderedCatalog.map { ActivityEntity(id: $0.id, name: $0.name, detail: vm.detailText($0)) }
    }

    static func lastError(or fallback: String) -> SiriMessage {
        let vm = AppViewModel.shared
        let message = vm.errorMessage ?? fallback
        vm.errorMessage = nil
        return SiriMessage(message)
    }

    static func isScheduled(name: String, on date: Date) -> Bool {
        AppViewModel.shared.schedule(for: date).schedule?.intervals
            .contains { $0.activities.contains { $0.name == name } } ?? false
    }

    /// The first activity in today's schedule that starts at or after `time` ("H:MM"),
    /// or exactly at `startingAt` when given.
    static func nextActivity(after time: String, startingAt exact: String? = nil) -> (name: String, start: String)? {
        guard let minute = try? TimeParser.parse(time) else { return nil }
        let upcoming = (AppViewModel.shared.schedule?.intervals ?? []).compactMap { interval -> (String, String, Int)? in
            guard let activity = interval.activities.first, let start = try? TimeParser.parse(interval.start),
                  start >= minute else { return nil }
            return (activity.name, interval.start, start)
        }.sorted { $0.2 < $1.2 }
        if let exact {
            return upcoming.first { $0.1 == exact }.map { ($0.0, $0.1) }
        }
        return upcoming.first.map { ($0.0, $0.1) }
    }

    static func dayName(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "today" }
        if calendar.isDateInTomorrow(date) { return "tomorrow" }
        return date.formatted(.dateTime.weekday(.wide).month(.wide).day())
    }

    static func spoken(minutes: Int) -> String {
        let hours = minutes / 60, rest = minutes % 60
        let hourText = hours == 1 ? "1 hour" : "\(hours) hours"
        let minuteText = rest == 1 ? "1 minute" : "\(rest) minutes"
        if hours == 0 { return minuteText }
        return rest == 0 ? hourText : "\(hourText) \(minuteText)"
    }
}
