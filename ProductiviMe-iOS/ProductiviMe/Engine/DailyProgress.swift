import Foundation

/// How a day's performance is measured. Chosen by the user in Settings.
enum ProgressMeasure: String, Codable, CaseIterable, Identifiable {
    /// Completed activities ÷ scheduled activities. Every activity counts equally.
    case task
    /// Completed priority points ÷ scheduled priority points.
    case priority
    /// Shows both measures side by side.
    case both

    var id: String { rawValue }

    var title: String {
        switch self {
        case .task: "Task Percentage"
        case .priority: "Priority Percentage"
        case .both: "Both"
        }
    }

    var explanation: String {
        switch self {
        case .task: "Every activity counts equally. Completing 3 of 4 activities is 75%."
        case .priority: "Activities count by their priority points. Completing 18 of 20 scheduled points is 90%."
        case .both: "See task and priority percentages side by side."
        }
    }

    /// The single measure used where only one number fits, such as goals.
    var primaryScoring: ScoringMode { self == .task ? .task : .priority }
}

enum ScoringMode: Hashable {
    case task, priority

    var shortTitle: String { self == .task ? "Tasks" : "Priority" }
    static let allModes: [ScoringMode] = [.task, .priority]
}

/// Turns activities into points. In task mode every activity is worth 1 point;
/// in priority mode a flexible activity is worth its priority (1–10), and required
/// or fixed-time activities are worth `requiredPoints` (0–10, set in Settings).
struct ProgressScoring {
    var mode: ScoringMode
    var requiredPoints: Int
    /// Used for days recorded before priorities were saved with each day's result.
    var fallbackPriorities: [UUID: Int] = [:]

    static let task = ProgressScoring(mode: .task, requiredPoints: 1)

    func points(for id: UUID, in record: DailyProgress) -> Int {
        guard mode == .priority else { return 1 }
        let priorities = record.priorities ?? fallbackPriorities
        return priorities[id] ?? requiredPoints
    }

    func scheduledPoints(_ record: DailyProgress) -> Int {
        record.scheduledIDs.reduce(0) { $0 + points(for: $1, in: record) }
    }

    func completedPoints(_ record: DailyProgress) -> Int {
        record.scheduledIDs.intersection(record.completedIDs).reduce(0) { $0 + points(for: $1, in: record) }
    }

    /// nil when the day has a conflict or nothing worth points was scheduled.
    func percentage(_ record: DailyProgress) -> Double? {
        guard !record.hasConflict else { return nil }
        let total = scheduledPoints(record)
        guard total > 0 else { return nil }
        return Double(completedPoints(record)) / Double(total) * 100
    }
}

/// A saved result, independent of later edits to the activity bank.
struct DailyProgress: Codable, Identifiable {
    let id: String
    let date: Date
    let scheduledIDs: Set<UUID>
    let completedIDs: Set<UUID>
    let hasConflict: Bool
    /// Priority of each flexible, non-required activity when the day was recorded.
    /// Activities missing from it are required or fixed-time. nil for older saved days.
    var priorities: [UUID: Int]? = nil

    var scheduledCount: Int { scheduledIDs.count }
    var completedCount: Int { scheduledIDs.intersection(completedIDs).count }
    /// Task percentage.
    var percentage: Double? { ProgressScoring.task.percentage(self) }
}

struct ProgressDay: Identifiable {
    let id: String
    let date: Date
    let result: DailyProgress?
    var percentage: Double? { result?.percentage }

    func percentage(using scoring: ProgressScoring) -> Double? {
        result.flatMap { scoring.percentage($0) }
    }
}

struct ProgressSummary {
    let completed: Int
    let scheduled: Int
    var percentage: Double? { scheduled > 0 ? Double(completed) / Double(scheduled) * 100 : nil }

    /// Totals points (or activities, in task mode) across every usable day.
    init(days: [ProgressDay], scoring: ProgressScoring = .task) {
        let results = days.compactMap(\.result).filter { !$0.hasConflict }
        completed = results.reduce(0) { $0 + scoring.completedPoints($1) }
        scheduled = results.reduce(0) { $0 + scoring.scheduledPoints($1) }
    }
}
